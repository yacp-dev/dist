# License helpers shared by audit_recipe.sh and yacp-port-package's
# preflight_bump.sh (source this file; it defines functions only).
# Needs bash 4+ (${var,,}).

# Splits SPDX expressions ("<key>\t<expression>" lines) into one
# "<key>\t<id>" line per license, dropping AND/OR, parentheses, WITH
# exceptions and a trailing period. The deprecated GNU ids are mapped to
# what SPDX says they mean: a bare GPL-2.0 is GPL-2.0-only, GPL-2.0+ is
# GPL-2.0-or-later.
spdx_ids() {
  awk -F '\t' '
    function norm(t) {
      if (t ~ /\+$/) { sub(/\+$/, "", t); return t "-or-later" }
      if (t ~ /^(A?GPL|LGPL|GFDL)-[0-9.]+$/) return t "-only"
      return t
    }
    {
      expr = $0; sub(/^[^\t]*\t/, "", expr)
      gsub(/[()]/, " ", expr)
      n = split(expr, tok, /[ \t]+/)
      skip = 0
      for (i = 1; i <= n; i++) {
        t = tok[i]
        if (t == "") continue
        if (skip) { skip = 0; continue }
        u = toupper(t)
        if (u == "AND" || u == "OR") continue
        if (u == "WITH") { skip = 1; continue }
        # A header ending its sentence ("BSD-3-Clause.") is the same id.
        sub(/\.+$/, "", t)
        if (t !~ /^[A-Za-z0-9][A-Za-z0-9.+-]*$/ || t !~ /[A-Za-z]/) continue
        print $1 "\t" norm(t)
      }
    }'
}

# GPL-2.0-or-later -> gpl-2.0: what a license text alone can tell.
license_base() {
  local id="${1,,}"
  id="${id%-only}"
  id="${id%-or-later}"
  printf '%s' "$id"
}

# Prints the SPDX id(s) (without -only/-or-later) of a license text, one
# per line, from wording each license's own text has. Prints nothing for
# a text it doesn't know.
identify_license_text() {
  # C locale: a license text can hold bytes that are invalid UTF-8 (a Latin-1
  # quote), which make macOS sed and tr fail
  # and bash's pattern matching miss. Every pattern here is ASCII.
  local -x LC_ALL=C
  local text
  # Without line-leading comment marks: a "# "-prefixed LICENSE would
  # split "used to # endorse" below. The same for a "/* ... */" block
  # comment written one line at a time,
  # whose "*/ /*" would split "General Public License".
  text="$(sed -E -e 's@^[[:space:]]*(#+|//+|/\*+|\*+|;+|--)[[:space:]]?@@' -e 's@[[:space:]]*\*+/[[:space:]]*$@@' "$1" | tr -s '[:space:]' ' ')"
  local gnu name ver
  for gnu in "GNU GENERAL PUBLIC LICENSE:GPL" "GNU LESSER GENERAL PUBLIC LICENSE:LGPL" \
             "GNU LIBRARY GENERAL PUBLIC LICENSE:LGPL" "GNU AFFERO GENERAL PUBLIC LICENSE:AGPL"; do
    name="${gnu%%:*}"
    if [[ "$text" =~ $name\ Version\ ([0-9.]+) ]]; then
      ver="${BASH_REMATCH[1]%.}"
      [[ "$ver" == *.* ]] || ver="$ver.0"
      echo "${gnu##*:}-$ver"
    fi
  done
  [[ "$text" == *"Apache License"*"Version 2.0"* ]] && echo "Apache-2.0"
  # CeCILL: the plain license is versioned at the end of
  # its text ("Version 2.0 dated 2006-09-05"); CeCILL-B and CeCILL-C are
  # licenses of their own, with no version in the SPDX id.
  if [[ "$text" == *"CeCILL FREE SOFTWARE LICENSE AGREEMENT"* &&
        "$text" =~ CeCILL\ FREE\ SOFTWARE\ LICENSE\ AGREEMENT.*Version\ ([0-9]+\.[0-9]+)\ dated ]]; then
    echo "CECILL-${BASH_REMATCH[1]}"
  fi
  [[ "$text" == *"CeCILL-B FREE SOFTWARE LICENSE AGREEMENT"* ]] && echo "CECILL-B"
  [[ "$text" == *"CeCILL-C FREE SOFTWARE LICENSE AGREEMENT"* ]] && echo "CECILL-C"
  [[ "$text" == *"Mozilla Public License Version 2.0"* || "$text" == *"Mozilla Public License, v. 2.0"* ]] && echo "MPL-2.0"
  # MPL 1.x's text has its title in capitals; a header's notice of it
  # ("subject to the Mozilla Public License Version 1.1") doesn't.
  [[ "$text" =~ MOZILLA\ PUBLIC\ LICENSE\ Version\ (1\.[01]) ]] && echo "MPL-${BASH_REMATCH[1]}"
  # NCSA opens with MIT's grant but keeps its notice with "the above
  # copyright notice, this list of conditions" instead (LLVM's).
  if [[ "$text" == *"University of Illinois/NCSA Open Source License"* ]]; then
    echo "NCSA"
  # Unicode's grant is MIT's, extended to "data files", with the notice
  # condition worded "this copyright and permission notice appear with
  # all copies", so without its title it would pass for MIT-0.
  elif [[ "$text" == *"UNICODE LICENSE V3"* ]]; then
    echo "Unicode-3.0"
  # MIT-0 is MIT without the condition to keep the notice. The
  # condition may name several notices ("The above copyright notices and
  # this permission notice").
  # The ICU License (SPDX ICU) is MIT's grant with the notice condition
  # worded "the above copyright notice(s) and this permission notice
  # appear in all copies", which isn't MIT's sentence and isn't MIT-0
  # either.
  elif [[ "$text" == *"ICU License"* ||
          "$text" == *"above copyright notice(s) and this permission notice appear in all copies"* ]]; then
    echo "ICU"
  elif [[ "$text" == *"Permission is hereby granted, free of charge, to any person obtaining a copy"* ]]; then
    if [[ "$text" == *"The above copyright notice and this permission notice"* ||
          "$text" == *"The above copyright notices and this permission notice"* ]]; then
      echo "MIT"
    else
      echo "MIT-0"
    fi
  fi
  # The BSD licenses grant it "provided that" conditions are met; a grant
  # with none ("... with or without modification, are permitted.", e.g. a
  # public-domain fallback) isn't one.
  # The conditions are the BSD ones only when the list starts with them: a
  # header that adds its own first ("1. This software is only used for
  # private, research, or academic purposes") is a custom license.
  # Three licenses carry a BSD grant inside a text of their own: CMU's
  # (SPDX BSD-Attribution-HPND-disclaimer, Cyrus SASL's), with an
  # acknowledgment every redistribution keeps and an HPND disclaimer,
  # the Sendmail license, which quotes Berkeley's conditions for the code
  # it embeds, and bzip2's. Their grant is no BSD license of its own unless the text
  # has another one (a file with two headers).
  local own=0 grants phrase="Redistribution and use in source and binary forms"
  if [[ "$text" == *"Redistributions of any form whatsoever must retain the following acknowledgment"* &&
        "$text" == *"DISCLAIMS ALL WARRANTIES WITH REGARD TO THIS SOFTWARE"* ]]; then
    echo "BSD-Attribution-HPND-disclaimer"
    own=1
  fi
  if [[ "$text" == *"SENDMAIL LICENSE"* && "$text" == *"license is obtained from Sendmail, Inc."* ]]; then
    echo "Sendmail"
    own=1
  fi
  # bzip2's license (SPDX bzip2-1.0.6) is BSD's grant with zlib-like
  # conditions in place of the notice ones; its non-endorsement clause
  # would read as BSD-3-Clause.
  if [[ "$text" == *"$phrase"* &&
        "$text" == *"The origin of this software must not be misrepresented"* &&
        "$text" == *"Altered source versions must be plainly marked"* ]]; then
    echo "bzip2-1.0.6"
    own=1
  fi
  grants="${text//"$phrase"/}"
  grants=$(( (${#text} - ${#grants}) / ${#phrase} ))
  if (( own && grants <= 1 )); then
    :
  elif [[ "$text" == *"Redistribution and use in source and binary forms"*"provided that"* &&
        "$text" =~ provided\ that[^.]{0,60}:?\ ?[-*0-9.\(\)\ ]{0,8}Redistributions?\ of\ source\ code ]]; then
    if [[ "$text" == *"advertising materials"* ]]; then
      echo "BSD-4-Clause"
    elif [[ "$text" == *"Neither the name"* || "$text" == *"used to endorse or promote"* ]]; then
      # The Clear BSD License is the 3-clause text plus an explicit
      # denial of patent rights.
      if [[ "$text" == *"NO EXPRESS OR IMPLIED LICENSES TO ANY PARTY'S PATENT RIGHTS ARE GRANTED"* ]]; then
        echo "BSD-3-Clause-Clear"
      # BSD-3-Clause-LBNL is the 3-clause text plus the
      # "Enhancements" grant to Lawrence Berkeley National Laboratory.
      elif [[ "$text" == *"You are under no obligation whatsoever to provide any bug fixes"*"Enhancements"* ]]; then
        echo "BSD-3-Clause-LBNL"
      else
        echo "BSD-3-Clause"
      fi
    else
      echo "BSD-2-Clause"
    fi
  fi
  # 0BSD is ISC without the condition to keep the notice.
  if [[ "$text" == *"Permission to use, copy, modify, and"*"distribute this software for any purpose with or without fee is hereby granted"* ]]; then
    if [[ "$text" == *"provided that the above copyright notice"* ]]; then
      echo "ISC"
    else
      echo "0BSD"
    fi
  fi
  [[ "$text" == *"provided 'as-is', without any express or implied warranty"*"Altered source versions must be plainly marked"* ]] && echo "Zlib"
  # Henry Spencer's regex licenses. The 1986 and 1994 grants differ in
  # what they allow ("to redistribute it freely" / "to alter it and
  # redistribute it"); the 1999 one is a BSD-like grant whose condition
  # isn't BSD's "Redistributions of source code". A text often carries
  # one of them next to Berkeley's BSD-3-Clause (OpenBSD's COPYRIGHT of
  # its regex).
  [[ "$text" == *"Permission is granted to anyone to use this software for any purpose on any computer system, and to redistribute it freely"* ]] && echo "Spencer-86"
  [[ "$text" == *"Permission is granted to anyone to use this software for any purpose on any computer system, and to alter it and redistribute it"*"This notice may not be removed or altered"* ]] && echo "Spencer-94"
  [[ "$text" == *"with or without modification - are permitted for any purpose, provided that redistributions in source form retain this entire copyright notice"* ]] && echo "Spencer-99"
  [[ "$text" == *"Boost Software License - Version 1.0"* ]] && echo "BSL-1.0"
  [[ "$text" == *"This is free and unencumbered software released into the public domain"* ]] && echo "Unlicense"
  # The space after the dash isn't always there ("Eclipse Public
  # License -v 1.0").
  [[ "$text" =~ Eclipse\ Public\ License\ -\ ?v\ 2\.0 ]] && echo "EPL-2.0"
  [[ "$text" =~ Eclipse\ Public\ License\ -\ ?v\ 1\.0 ]] && echo "EPL-1.0"
  [[ "$text" == *"The Artistic License 2.0"* ]] && echo "Artistic-2.0"
  [[ "$text" == *"CC0 1.0 Universal"* ]] && echo "CC0-1.0"
  [[ "$text" == *"PYTHON SOFTWARE FOUNDATION LICENSE VERSION 2"* ]] && echo "PSF-2.0"
  [[ "$text" == *"Server Side Public License, version 1"* ]] && echo "SSPL-1.0"
  # Sam Hocevar's WTFPL: its name spells out the f-word
  # and the version is in the title, so the title alone tells it.
  [[ "$text" == *"DO WHAT THE FUCK YOU WANT TO PUBLIC LICENSE"* ]] && echo "WTFPL"
  return 0
}

# Prints, NUL-separated and sorted, the license text files under a source
# tree -- by name, as audit_recipe.sh looks for them at every depth -- in
# the form <dir>/<relative path>, with the top-level ones named after
# their license (license_named_text_files).
license_text_files() {
  { find "$1" \( -name .git -o -name CYGWIN-PATCHES \) -prune -o -type f \
      \( -iname 'COPYING*' -o -iname 'LICENSE*' -o -iname 'LICENCE*' -o -iname 'COPYRIGHT*' -o -iname 'UNLICENSE*' \) \
      -print0 2>/dev/null
    license_named_text_files "$1"
  } | sort -z
}

# Prints, NUL-separated and sorted, the license texts at the top of a source
# tree that are named after their license rather than COPYING/LICENSE
# (LGPL_V2, ASF-2.0, GPL-3, APACHE-2.0, MPL-2.0). Only texts
# identify_license_text recognizes are printed: a name alone doesn't make
# a license text (a gpl.h, an MPL-licensed source file).
license_named_text_files() {
  local f
  while IFS= read -r -d '' f; do
    [[ -n "$(identify_license_text "$f")" ]] && printf '%s\0' "$f"
  done < <(find "$1" -mindepth 1 -maxdepth 1 -type f \
             \( -iname '*GPL*' -o -iname 'ASF*' -o -iname 'APACHE*' -o -iname 'MPL*' \
                -o -iname 'EPL*' -o -iname 'ARTISTIC*' \) \
             ! \( -iname 'COPYING*' -o -iname 'LICENSE*' -o -iname 'LICENCE*' -o -iname 'COPYRIGHT*' -o -iname 'UNLICENSE*' \) \
             -print0 2>/dev/null | sort -z)
}

# Prints the "-or-later" GNU license(s) a source file's header names in
# prose, one SPDX id per line (GPL-2.0-or-later): the standard notice
# ("either version 2 of the License, or (at your option) any later
# version") and its short forms ("License: GPL version 2 or later",
# "GPLv2+"). A notice that names a version without "or later" isn't
# recognized: it would need "-only", which prose says less reliably.
identify_license_notice() {
  local -x LC_ALL=C
  local text fam ver
  text="$(sed -E -e 's@^[[:space:]]*(#+|//+|/\*+|\*+|;+|--)[[:space:]]?@@' -e 's@[[:space:]]*\*+/[[:space:]]*$@@' "$1" | tr -s '[:space:]' ' ')"
  # Each "General Public License" up to the next one, so that a sentence
  # naming two (Mozilla's tri-license: "either the GNU General Public
  # License Version 2 or later (the "GPL"), or the GNU Lesser General
  # Public License Version 2.1 or later") gives both, each with the
  # family the words right before it say.
  local rest="$text" seg before
  while [[ "$rest" == *"General Public License"* ]]; do
    before="${rest%%General Public License*}"
    rest="${rest#*General Public License}"
    seg="General Public License${rest%%General Public License*}"
    [[ "$seg" =~ ^General\ Public\ License[^.]{0,200}[Vv]ersion\ ([0-9]+(\.[0-9]+)?)[^.\;]{0,80}(any\ later\ version|or\ later) ]] || continue
    ver="${BASH_REMATCH[1]}"
    fam=GPL
    [[ "$before" =~ (Lesser|Library)\ $ ]] && fam=LGPL
    [[ "$before" =~ Affero\ $ ]] && fam=AGPL
    [[ "$ver" == *.* ]] || ver="$ver.0"
    echo "$fam-$ver-or-later"
  done
  if [[ "$text" =~ (^|[^A-Za-z])(AGPL|LGPL|GPL)[\ -]*(version\ |v)?([0-9]+(\.[0-9]+)?)(\ or\ later|\ or\ any\ later|\+) ]]; then
    fam="${BASH_REMATCH[2]}"
    ver="${BASH_REMATCH[4]}"
    [[ "$ver" == *.* ]] || ver="$ver.0"
    echo "$fam-$ver-or-later"
  fi
  # The CeCILL notice follows the GNU one's wording ("the CeCILL
  # License as published by the CEA-CNRS-INRIA; either version 2 of the
  # License, or (at your option) any later version"). SPDX has no
  # CECILL-*-or-later id: like the GNU ones above, it only says which
  # CeCILL versions LICENSE may name.
  if [[ "$text" =~ CeCILL\ [^.]{0,200}[Vv]ersion\ ([0-9]+(\.[0-9]+)?)[^.\;]{0,80}(any\ later\ version|or\ later) ]]; then
    ver="${BASH_REMATCH[1]}"
    [[ "$ver" == *.* ]] || ver="$ver.0"
    echo "CECILL-$ver-or-later"
  fi
}

# Prints the SPDX id(s) a source file's header names in a one-line
# notice instead of the license text ("Licensed under the MIT License
# (the "License"); you may not use this file except in compliance with
# the License."), one per line. Only a license without versions is
# recognized: a notice naming a versioned one says less reliably which
# version than its text does.
identify_license_name_notice() {
  local -x LC_ALL=C
  local text
  text="$(sed -E -e 's@^[[:space:]]*(#+|//+|/\*+|\*+|;+|--)[[:space:]]?@@' -e 's@[[:space:]]*\*+/[[:space:]]*$@@' "$1" | tr -s '[:space:]' ' ')"
  [[ "$text" =~ (Licensed|licensed|released|distributed)\ under\ the\ (terms\ of\ the\ )?MIT\ [Ll]icen[cs]e ]] && echo "MIT"
  return 0
}

# Whether the first version is not newer than the second (2.0, 3.0).
license_version_le() {
  [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]]
}

# Whether one of the SPDX ids given after the first argument is an
# "-or-later" license that covers license <base> (gpl-3.0): same family,
# and a version no newer. GPL-2.0-or-later allows a GPL-3.0 text.
license_or_later_covers() {
  local base="$1" r rb
  shift
  for r in "$@"; do
    [[ "$r" == *-or-later ]] || continue
    rb="$(license_base "$r")"
    [[ "${rb%-*}" == "${base%-*}" ]] || continue
    license_version_le "${rb##*-}" "${base##*-}" && return 0
  done
  return 1
}
