# Whether a card is the night agent's work, from one API answer (estate ADR-058
# point 5): the operator gave it the label and nobody has changed it since.
#   $mode     "ready", or "taken" once cards.sh has dropped the label
#   $repos    the repos of repos.txt
# Prints {rule} for a refusal, or {repo, text}, the text being all that may leave
# the private repo.
def names: [.labels.nodes[].name];
def events($type): [.timelineItems.nodes[] | select(.__typename == $type)];

def section:
  ((.body // "") | gsub("\r\n?"; "\n") | split("\n")) as $l
  # Any line that opens with the heading's words counts, so a card cannot show one and hold another.
  | [range($l | length) | select($l[.] | gsub("<[^>]*>"; "") | test("^[ \t#*_>-]*avalik ülesanne"; "i"))] as $heads
  | if ($heads | length) == 0 then {rule: "no-section"}
    elif ($heads | length) > 1 then {rule: "two-sections"}
    elif ($l[$heads[0]] | test("^## Avalik ülesanne[ \t]*$") | not) then {rule: "no-section"}
    # What stands inside a comment is not on the page the operator read. cards.py writes whole ones.
    elif ($l[:$heads[0]] | join("\n") | test("<\\?|<!(?!--)") or (split("<!--") | length > 1 and (last | contains("-->") | not))) then {rule: "comment"}
    else
      ($heads[0] + 1) as $from
      # cards.py keeps a card's private part in a <details> fold, so its edges end the section too.
      | ([range($from; $l | length)
          | select($l[.] | test("^ {0,3}(#{1,6}([ \t]|$)|</?details|<!-- seis -->)"))][0]) as $to
      | if $to == null then {rule: "no-end"}
        else ($l[$from:$to] | join("\n") | gsub("^\\s+|\\s+$"; "")) as $text
          | if $text == "" then {rule: "no-section"}
            # HTML and link definitions can hold words that do not show on the page.
            elif ($text | test("<[A-Za-z/!?]|\\]:")) then {rule: "comment"}
            elif ($text | test("khe-meta"; "i")) then {rule: "private-link"}
            # The next heading was looked for by its # alone.
            elif ($text | test("[^\\s][^\n]*\n {0,3}(=+|-+)[ \t]*(\n|$)")) then {rule: "underlined"}
            elif ([$text | split("\n")[] | select(test("^ {0,3}(```|~~~)"))] | length) % 2 == 1 or ($text | test("````|~~~~")) then {rule: "open-fence"}
            elif ($text | length) > 8000 then {rule: "too-long"}
            else {text: $text} end
        end
    end;

names as $names
| [$names[] | select(startswith("repo:")) | .[5:]] as $repo
| ([events("LabeledEvent")[] | select(.label.name == $label)] | sort_by(.createdAt) | last) as $given
| ([events("UnlabeledEvent")[] | select(.label.name == $label)] | sort_by(.createdAt) | last) as $dropped
| if .state != "OPEN" then {rule: "closed"}
  elif $mode == "ready" and ($names | index($label)) == null then {rule: "no-label"}
  elif $mode == "taken" and ($names | index($label)) != null then {rule: "changed"}
  elif $given == null or $given.actor.login != $operator or $given.actor.__typename != "User" then {rule: "not-operator"}
  elif $mode == "taken" and ($dropped == null or $dropped.createdAt < $given.createdAt or $dropped.actor.login != $bot) then {rule: "changed"}
  elif any(.blockedBy.nodes[]; .state == "OPEN") then {rule: "blocked"}
  # The label hands over a card that was the operator's; one assigned after it is theirs again.
  elif any(.assignees.nodes[]; .login != $operator) or any(events("AssignedEvent")[]; .createdAt > $given.createdAt) then {rule: "assigned"}
  elif (.status.name // "Todo") != (if $mode == "taken" then "In progress" else "Todo" end) then {rule: "state"}
  # The labels that held the state until 2026-12-28 (scripts/cards.py OLD_STATES).
  elif any($names[]; . == "töös" or . == "vaata üle" or . == "pausil") then {rule: "state"}
  elif (.lastEditedAt // "") >= $given.createdAt then {rule: "changed"}
  elif any(events("RenamedTitleEvent")[]; .createdAt >= $given.createdAt) then {rule: "changed"}
  # Later only, not in the same second: the phone saves two labels at once.
  elif any((events("LabeledEvent") + events("UnlabeledEvent"))[]; (.label.name | startswith("repo:")) and .createdAt > $given.createdAt) then {rule: "changed"}
  elif ($repo | length) != 1 then {rule: "repo-count"}
  elif ($repos | index($repo[0])) == null then {rule: "repo-not-listed"}
  else section | if .rule then . else . + {repo: $repo[0]} end
  end
