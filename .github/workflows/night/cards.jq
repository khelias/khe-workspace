# The body of a card the night agent hands back: a new first line, what the card was
# made for kept unseen beside it, and one line in its Seis block. The form is that of
# scripts/cards.py (with_first, with_block).
include "words";
def clean: gsub("[<>\r\n]"; " ") | .[0:200] | quiet;
def fold: "<details><summary>Agendile</summary>";

(if .result == "pr" then
   {first: ((if .draft then "Loe öise agendi mustandi märkusi ja otsusta: " else "Vaata öise agendi PR üle ja liida: " end) + "\(.url), 5 min"),
    line: "\($pr_line) \(.url) - \(.line // "" | clean)"}
 elif .result == "question" then
   {first: "Vasta öise agendi küsimusele osas Avalik ülesanne ja pane silt öösel uuesti, 5 min",
    line: "Öine agent küsib: \(.text | clean)"}
 elif .rule == "steps-left" then
   {first: "Tee kaardi ülejäänud sammud ja sulge kaart: öise agendi PR on liidetud, 5 min",
    line: "Öine agent: \(said(.rule))"}
 elif .rule == "pr-closed" then
   {first: "Otsusta, mis kaardist saab: öise agendi PR suleti liitmata, 5 min", line: "Öine agent: \(said(.rule))"}
 else
   {first: "Vaata, miks öine agent ei saanud tööd valmis, ja pane silt öösel uuesti või jäta endale, 5 min",
    line: "Öine agent ei saanud valmis: \(said(.rule // "failed"))"}
 end) as $new
| ($body | gsub("\r\n?"; "\n") | split("\n")) as $l
| (if $l[0] | startswith("#") then [""] + $l else $l[1:] | if (.[0] // "" | test("^<!-- töö: .* -->$")) then . else ["<!-- töö: \($l[0] | gsub("-->"; "")) -->"] + . end end) as $rest
| ([$new.first] + $rest | join("\n")) as $text
| (($text | capture("^(?<before>.*?)\n<!-- seis -->\n(?<note>.*?)\n<!-- /seis -->(?<after>.*)$"; "p"))
   // ($text | split(fold) as $p
       | {before: $p[0], note: "", after: (if ($p | length) > 1 then "\n\n" + fold + ($p[1:] | join(fold)) else "" end)}))
| ([.note | split("\n")[] | select((startswith("### Seis") or startswith($pr_line) or startswith("Öine agent")) | not)]
   | join("\n") | gsub("^\\s+|\\s+$"; "")) as $note
| "\(.before | sub("\\s+$"; ""))\n\n<!-- seis -->\n### Seis\n\(if $note == "" then "" else $note + "\n\n" end)\($new.line)\n<!-- /seis -->\(.after | sub("\\s+$"; ""))\n"
