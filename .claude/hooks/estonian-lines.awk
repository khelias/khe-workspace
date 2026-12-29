# Reads a commit's changes and prints each Estonian line it may add, as
# <file> TAB <line> TAB <text>. commit-gate.sh runs it, to ask for the
# eesti-keel skill before a commit that adds text people read.
#   { echo "# staged";   git diff --cached --no-renames -U999999 <base>
#     echo "# unstaged"; git diff --no-renames -U999999; } |
#     LC_ALL=C awk -v repo=<name> -f estonian-lines.awk
# The diffs carry each file whole, since a line may be Estonian only by what
# stands above it (an et: key, a lang="et" page). Without renames, since a
# draft moved to a published folder is new there.
#
# A line counts when one stretch of its text, outside comments, has two words
# or more and
#   - one of them has õ, ä, ö or ü, or a double a or u, or
#   - two of them are common Estonian words, not both English ones too, or
#   - it stands where Estonian is kept: a file named et, an et: key, lang="et".
# A line that only moved does not count. Left out: lock files, tests, and
# Markdown, but for the two folders whose Markdown is read as pages.
# Bytes, not characters: macOS awk, gawk and mawk differ on UTF-8, so õ, ä, ö
# and ü become the byte \001 first.

BEGIN {
    W = "[A-Za-z\001]"
    n = split("ja ei kui siis mis ning aga kas oma sinu selle kus veel nii seda mida kuni enne ka et ma sa ta " \
        "iga kes kuidas miks mitte pole vaid juba siin seal alates kokku edasi tagasi valmis korda kolm kaks viis " \
        "minut minutit sekund sekundit tundi kell andmed vali lisa muuda otsi salvesta kustuta", w, " ")
    for (i = 1; i <= n; i++) common[w[i]] = 1
    # English words too, so two of these alone say nothing.
    n = split("on see", w, " ")
    for (i = 1; i <= n; i++) common[w[i]] = 2
    n = split("the and of is to a in with for from this it its by at as are was that not", w, " ")
    for (i = 1; i <= n; i++) english[w[i]] = 1
    part = "staged"
}

function left_out(p,    b) {
    b = tolower(p); sub(/.*\//, "", b)
    if (b ~ /\.lock$/ || b == "package-lock.json" || b == "pnpm-lock.yaml") return 1
    if (tolower(p) ~ /(^|\/)(tests?|__tests__|__snapshots__|__fixtures__|e2e|fixtures|testdata)\//) return 1
    if (b ~ /(^|[._-])(test|spec)[._-]/) return 1
    if (b ~ /\.(md|markdown)$/)
        return !((repo == "khe-bunny-tales" && p ~ /^(stories|kids)\//) || (repo == "khe-makett" && p ~ /^makett\//))
    return 0
}

function kind_of(p,    e) {
    e = tolower(p); sub(/.*\//, "", e)
    if (e !~ /\./) return "hash"
    sub(/.*\./, "", e)
    if (e ~ /^(html?|astro|vue|svelte|svg|xml|jinja2?|j2|njk)$/) return "html"
    if (e ~ /^(ya?ml|toml|py|sh|bash|zsh|conf|cfg|ini|rb|env)$/) return e ~ /^ya?ml$/ ? "yaml" : "hash"
    if (e ~ /^(md|markdown|txt|csv)$/) return "text"
    if (e ~ /^(awk|gitignore|dockerignore|gitattributes|ps1|mk|tf|service|timer|jq|pl|r|example|sample)$/) return "hash"
    return e ~ /^[jt]sx$/ ? "jsx" : "code"
}

# õ, ä, ö, ü as \001, also as JSON and HTML write them; a placeholder as a word.
function plain(s,    at) {
    gsub(/õ|ä|ö|ü|Õ|Ä|Ö|Ü/, "\001", s)
    gsub(/\\u00([fF]5|[eE]4|[fF]6|[fF][cC]|[dD]5|[cC]4|[dD]6|[dD][cC])/, "\001", s)
    gsub(/&([oO]tilde|[aA]uml|[oO]uml|[uU]uml);/, "\001", s)
    gsub(/š|ž|Š|Ž/, "z", s)
    gsub(/#[0-9A-Fa-f]+|[A-Za-z0-9]*[0-9][A-Za-z]+[0-9][A-Za-z0-9]*/, " ", s) # a colour, a hash
    # An apostrophe inside a name ends no string: Lallipall'i.
    while (match(s, /[A-Za-z\001][A-Za-z\001]'[a-z]+[ .,!?:]/)) {
        at = RSTART + 2
        if (open_quote(substr(s, 1, at - 1)) == "'") break
        s = substr(s, 1, at - 1) "-" substr(s, at + 1)
    }
    gsub(/<\/?(b|i|em|strong|code|small|sup|sub|br)( [^<>]*)?\/?>/, " ", s)
    gsub(/\\[nrt]|&nbsp;| /, " ", s)
    gsub(/\$\{[^{}]*\}|\{\{[^{}]*\}\}|\{%[^{}]*%\}|\{[A-Za-z_][A-Za-z0-9_.]*\}/, " Xx ", s)
    return s
}

# The quote of the string open at the end of s, or nothing.
function open_quote(s,    q, c) {
    gsub(/[a-z]'(s|t|re|ll|ve)[^A-Za-z]/, " ", s)
    q = ""
    while (match(s, /\\.|["'`]/)) {
        c = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
        if (length(c) == 1) q = q == "" ? c : (q == c ? "" : q)
    }
    return q
}

# The line without its comments. in_c holds the end of a comment left open. A
# marker inside a string opens none, and one that is not after a space, a
# bracket or nothing is a glob or an address.
function uncommented(s,    at, from, end, i) {
    if (in_c != "") {
        at = index(s, in_c)
        if (!at) return ""
        s = substr(s, at + length(in_c)); in_c = ""
    }
    if (kind == "text") return s
    from = 1
    if (kind == "hash" || kind == "yaml") {
        if (block >= 0) return s # a # in YAML block text is text
        while (match(substr(s, from), /(^|[ \t])#/)) {
            at = from + RSTART + RLENGTH - 2
            if (open_quote(substr(s, 1, at - 1)) == "") return substr(s, 1, at - 1)
            from = at + 1
        }
        return s
    }
    while (match(substr(s, from), opens)) {
        at = from + RSTART - 1; end = substr(s, at, 1) == "<" ? "-->" : "#}"
        if (kind != "html" && open_quote(substr(s, 1, at - 1)) != "") { from = at + 4; continue }
        i = index(substr(s, at), end)
        if (!i) { in_c = end; return substr(s, 1, at - 1) }
        s = substr(s, 1, at - 1) substr(s, at + i - 1 + length(end))
        from = at
    }
    from = 1
    while (match(substr(s, from), /(^|[ \t{}(,;])\/[*\/]/)) {
        at = from + RSTART + RLENGTH - 3
        if (open_quote(substr(s, 1, at - 1)) != "") { from = at + 2; continue }
        if (substr(s, at + 1, 1) == "/") return substr(s, 1, at - 1)
        i = index(substr(s, at + 2), "*/")
        if (!i) { in_c = "*/"; return substr(s, 1, at - 1) }
        s = substr(s, 1, at - 1) substr(s, at + i + 3)
        from = at
    }
    return s
}

# How many words, set apart by spaces: a slug, a path or a file name is one
# thing and none of them.
function words(s,    t, n, i, k) {
    n = split(s, t, /[ \t]+/); k = 0
    for (i = 1; i <= n; i++) if (t[i] ~ W W && t[i] !~ /[_=\/\\]|[A-Za-z0-9][.:][A-Za-z0-9]|-.*-/) k++
    return k
}

# Estonian by its own words. English that names an Estonian thing ("the page
# Süsteem") shows by the small words around it, or by where it stands.
function by_words(s, here,    p, n, i, t, o, m, j, est, eng, sign, seen) {
    n = split(s, p, /["'`<>{}|]/)
    for (i = 1; i <= n; i++) {
        if (words(p[i]) < 2) continue
        m = split(tolower(p[i]), t, /[^a-z\001]+/)
        split(p[i], o, /[^A-Za-z\001]+/) # as written: extraArgs has no double a
        est = eng = sign = 0; split("", seen)
        for (j = 1; j <= m; j++) {
            if (t[j] in seen) continue
            seen[t[j]] = 1
            if (t[j] ~ /\001/ || p[i] ~ /[A-Z0-9]-(i|is|ist|it|ga|le|ni|ks|sse)([^A-Za-z-]|$)/ || (o[j] ~ /aa|uu|^Aa|^Uu/ && t[j] ~ /..../ && t[j] !~ /uuid|cuum|nuum|^saas$|^isaac|^aaron|bazaar/)) sign = 1
            if (t[j] in common) { est++; if (common[t[j]] == 1) est += 0.5 }
            if (t[j] in english) eng++
        }
        if (here != "en" && !eng && tolower(p[i]) ~ /(^|[^a-z])(see on|on see)([^a-z]|$)/) return 1
        # Two common words, one of them no English word.
        if (sign && here != "en" ? eng < 2 || est >= 1.5 : est >= 2.5) return 1
    }
    return 0
}

# Text of two words where Estonian is kept, whatever the words.
function by_place(s, how,    p, n, i, v) {
    if (how == "html") {
        v = s
        while (match(v, /(aria-label|alt|title|placeholder|content|label)="[^"]*"/)) {
            p[1] = substr(v, RSTART, RLENGTH); v = substr(v, RSTART + RLENGTH)
            sub(/^[^"]*"/, "", p[1])
            if (p[1] !~ /[=\/]/ && words(p[1]) > 1) return 1
        }
        if (s ~ /^[ \t]*[A-Za-z@:-]+=["'{]/) return 0
        # What another language's element holds is not Estonian.
        gsub(/<[^<>]*[ \t]lang="(en|ru|fi|de|sv|lv|lt|fr|es|pl|no|nb|da)[-"][^<>]*>[^<]*/, "", s)
        gsub(/<[^<>]*>/, "\"", s); sub(/<[^<]*$/, "", s); sub(/^[^<"]*>/, "", s)
        n = split(s, p, "\"")
        for (i = 1; i <= n; i++) if (p[i] !~ /[{}=;]/ && words(p[i]) > 1) return 1
        return 0
    }
    if (how == "text") return words(s) > 1
    if (how == "yaml") {
        sub(/^[ \t]*(- +)?["']?[A-Za-z0-9_-]+["']?:([ \t]+|$)/, "", s)
        return s !~ /\{\{|\{%|^[ \t]*[\[{]/ && words(s) > 1
    }
    n = split(s, p, /["'`]/)
    for (i = 2; i <= n; i += 2) if (words(p[i]) > 1) return 1
    # A line inside a template string has no quotes of its own.
    return n == 1 && s !~ /[{}()=;:]/ && words(s) > 1
}

# A key's scope ends where the indentation does, an element's at its own end.
function push(ind, l, tag, open) {
    depth++; at_ind[depth] = ind; lang[depth] = l; name[depth] = tag; left[depth] = open
    dash[depth] = s_dash && key == ind
}
function ended(ind) {
    if (name[depth] != "") return 0
    # A YAML list may stand as deep as the key it belongs to.
    if (at_ind[depth] == ind && kind == "yaml" && s_dash && !dash[depth]) return 0
    return at_ind[depth] >= ind
}
# How many more of the element s opens than it closes.
function opened(s, tag,    o, c) {
    gsub("<" tag "([ \t][^<>]*)?/>", "", s)
    o = gsub("<" tag "([ \t>]|$)", "&", s); c = gsub("</" tag ">", "&", s)
    return o - c
}
# The element that carries the lang attribute, or nothing.
function lang_tag(s) {
    if (!match(s, /<[A-Za-z][A-Za-z0-9]*([ \t][^<>]*)?[ \t]lang=/)) return ""
    s = substr(s, RSTART + 1); match(s, /^[A-Za-z0-9]+/)
    return substr(s, 1, RLENGTH)
}
function push_lang(s, ind, l,    tag, n) {
    tag = lang_tag(s); n = tag == "" ? 0 : opened(s, tag)
    if (tag == "" || n > 0) push(ind, l, tag, n)
    fresh = 1
}

# Follows the file line by line; returns 1 when this line is Estonian.
function estonian(raw,    s, ind, how, here, rest, hit, l) {
    sub(/\r$/, "", raw)
    # A bundle is built from sources that are in the commit too. Of another long
    # line the start is enough, and the time grows with the square of the length.
    if (bundle && length(raw) > 5000) return 0
    s = plain(substr(raw, 1, 20000))
    if (s !~ /[^ \t]/) return 0
    match(s, /^[ \t]*/); ind = RLENGTH
    # In a list item a key stands after its dash.
    if (kind == "yaml" && match(s, /^[ \t]*- +[A-Za-z0-9_"'-]+:/)) { match(s, /^[ \t]*- +/); key = RLENGTH } else key = ind
    if (ind <= block) block = -1
    s = uncommented(s)
    if (s !~ /[^ \t]/) return 0
    s_dash = s ~ /^[ \t]*- /; fresh = 0
    while (depth && ended(ind)) depth--
    if (kind == "html" && s ~ /<\/(script|style)>/) script = 0
    how = kind == "jsx" ? "code" : kind
    if (script) how = "code"
    here = depth ? lang[depth] : (script ? "" : base)
    if (kind == "html" && s ~ /<(script|style)[ >]/ && s !~ /<\/(script|style)>/) {
        script = 1; sub(/<(script|style)[ >].*$/, "", s)
        return (here == "et" && by_place(s, "html")) || by_words(s, here)
    }

    if (match(s, /(^|[^A-Za-z0-9_.$:\/-])["']?(et|et-EE|et_EE)["']?[ \t]*[:=]([ \t]|$)/)) {
        rest = substr(s, RSTART + RLENGTH)
        l = rest; gsub(/[ \t]+$/, "", l)
        if (l ~ /^[|>][-+0-9]*$/ || l == "" || l ~ /[\[{(`]$/) push(key, "et", "", 0)
        if (match(rest, /[ ,{]["']?(en|ru|fi|de)["']?[ \t]*:/)) rest = substr(rest, 1, RSTART)
        if (how == "yaml" ? words(rest) > 1 : by_place(rest, "code")) hit = 1
    } else if (match(s, /(^|[^A-Za-z0-9_.$:\/-])["']?(en|ru|fi|de)["']?[ \t]*[:=][ \t]*([|>][-+0-9]*|[\[{(`])?[ \t]*$/)) {
        push(key, "en", "", 0)
    } else if (match(s, /(^|[^a-z])lang=\{?["']et(-EE)?["']/)) {
        # In code <html lang="et"> is a string it writes, not its own language.
        if (s ~ /<html[ >]/) { if (kind == "html") { base = "et"; hit = by_place(s, "html") } }
        else {
            push_lang(s, ind, "et")
            if (by_place(s, "html")) hit = 1
        }
    } else if (s ~ /^[ \t]*<[^<>]*[ \t]lang="(en|ru|fi|de|sv|lv|lt|fr|es|pl|no|nb|da)[-"]/ && (s ~ /<html[ >]/ || opened(s, lang_tag(s)) > 0)) {
        if (s ~ /<html[ >]/) { if (kind == "html") base = "en" }
        else push_lang(s, ind, "en")
    } else if (here == "et" && by_place(s, kind == "jsx" ? (s ~ /<|^[^"'`]*$/ ? "html" : "code") : how)) hit = 1
    if (depth && name[depth] != "" && !fresh && (left[depth] += opened(s, name[depth])) <= 0) depth--
    if (kind == "yaml" && block < 0 && s ~ /(:|-)[ \t]+[|>][-+0-9]*[ \t]*$/) block = key
    # Another language's own value beside an et: one.
    gsub(/(^|[ ,{])["']?(de|fi|ru|sv)["']?: *("[^"]*"|'[^']*')/, " ", s)
    return hit || by_words(s, here)
}

function trimmed(s) { gsub(/^[ \t]+|[ \t\r,]+$/, "", s); return s }

/^# (staged|unstaged)$/ { part = $2; in_hunk = 0; next }
/^diff --(git|cc|combined) / { in_hunk = 0; skip = 1; next }
function path(s) { s = substr(s, 5); sub(/\t$/, "", s); sub(/^"?[ab]\//, "", s); sub(/"$/, "", s); return s }
# What leaves a file the rule does not read is not known text elsewhere.
!in_hunk && /^--- / { was_out = left_out(path($0)); next }
!in_hunk && /^\+\+\+ / {
    file = path($0)
    skip = file == "/dev/null" ? was_out : left_out(file)
    bundle = tolower(file) ~ /\.([cm]?js|css)$/; block = -1
    kind = kind_of(file); opens = tolower(file) ~ /\.(jinja2?|j2|njk)$/ ? "<!--|[{]#" : "<!--"; depth = 0; script = 0; in_c = ""
    base = file ~ /(^|[\/._-])et(\.[A-Za-z0-9]+|\/.*)$/ ? "et" : file ~ /(^|[\/._-])en(\.[A-Za-z0-9]+|\/.*)$/ ? "en" : ""
    next
}
/^@@ / && !in_hunk { in_hunk = 1; ln = 1; if (match($0, /\+[0-9]+/)) ln = substr($0, RSTART + 1, RLENGTH - 1) + 0; next }
/^@@ / { if (match($0, /\+[0-9]+/)) ln = substr($0, RSTART + 1, RLENGTH - 1) + 0; depth = 0; next }
!in_hunk || skip { next }
/^-/ { gone[part, trimmed(substr($0, 2))] = 1; next }
/^\\/ { next }
{
    text = substr($0, 2)
    if (estonian(text) && /^\+/) {
        found++; f_file[found] = file; f_ln[found] = ln; f_text[found] = trimmed(text); f_part[found] = part
    }
    ln++
}
# What is staged may be moved by a staged removal only: an unstaged one does
# not take the line out of the commit.
END {
    for (i = 1; i <= found; i++) {
        if (("staged", f_text[i]) in gone) continue
        if (f_part[i] != "staged" && ("unstaged", f_text[i]) in gone) continue
        printf "%s\t%d\t%s\n", f_file[i], f_ln[i], f_text[i]
    }
}
