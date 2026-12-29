# Shared by the night agent's jq: how its outcomes read, and text made harmless.

# What a refusal is called on the card.
def words: {
  "not-operator": "sildi pani keegi teine",
  "changed": "kaart muutus pärast sildi panemist, vaata üle ja pane silt uuesti",
  "repo-count": "kaardil peab olema täpselt üks repo silt",
  "repo-not-listed": "sellesse reposse öine agent ei lähe",
  "no-section": "puudub osa \"Avalik ülesanne\"",
  "two-sections": "osa \"Avalik ülesanne\" on kaardil kaks korda",
  "no-end": "osa \"Avalik ülesanne\" lõppu ei leitud, pane selle järele pealkiri",
  "comment": "avalikus osas või enne seda on HTML-i või peidetud teksti",
  "private-link": "avalikus osas on viide privaatsele repole",
  "underlined": "avalikus osas on alla joonitud pealkiri, kasuta pealkirjaks märki #",
  "open-fence": "avalikus osas jäi koodiplokk lahti",
  "too-long": "avalik osa on liiga pikk",
  "scan": "avalikus osas on isikuandmeid või võti",
  "pr-closed": "PR suleti liitmata",
  "steps-left": "PR on liidetud, aga kaardil on veel tegemata samme",
  "unreadable": "kaarti ei saanud lugeda",
  "not-taken": "kaarti ei saanud tööle võtta",
  "empty": "agent ei muutnud midagi",
  "too-big": "muudatus on liiga suur",
  "file-kind": "muudatuses on link, õiguste muutus või muu keelatud failitüüp",
  "binary": "muudatuses on fail, mida kontroll ei loe",
  "path": "muudatus puudutab kaitstud faili",
  "patch": "muudatus ei lähe repo peale",
  "patch-scan": "muudatuses on isikuandmeid või võti",
  "text": "PR-i kirjeldus on puudu või vales vormis",
  "text-scan": "PR-i kirjelduses on isikuandmeid, võti või viide kaardile",
  "push": "PR-i avamine ei õnnestunud",
  "failed": "töö katkes"
};
def said($rule): words[$rule] // words.failed;

# Each taken card with what came of it; one with no result at all has failed, so no
# card is left running.
def outcomes($taken; $results):
  [$taken[] | .card as $n | {card: $n} + (first($results[] | select(.card == $n)) // {result: "refused", rule: "failed"})];

# No mention pings anyone and no reference links anywhere, as in khe-homelab's
# scripts/agent-digest-post.sh.
def quiet:
  gsub("&(?=#|commat;)"; "&\u200b"; "i")
  | gsub("@(?=[A-Za-z0-9&])"; "@\u200b")
  | gsub("https?://(www\\.)?github\\.com/(?<r>[\\w.-]+/[\\w.-]+/(issues|pull|discussions)/[0-9]+)"; "https://redirect.github.com/\(.r)"; "i")
  | gsub("#(?=[0-9])"; "#\u200b")
  | gsub("(?<gh>\\bGH-)(?=[0-9])"; "\(.gh)\u200b"; "i");
