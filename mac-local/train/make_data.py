"""Synthetic router training data: request -> one label. Excludes every dev/holdout prompt."""
import json, random, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import planner
random.seed(7)
cities = "Madrid Tokyo Lima Oslo Cairo Dublin Prague Seoul Hanoi Austin Denver Marseille Naples Krakow Bruges Kyoto Bogota Perth Vancouver Athens".split()
things = ["sushi","ramen","jazz bars","coworking spaces","pharmacies","art museums","hiking trails","coffee shops","gyms","car rentals","flights","hotels","concerts","football matches","bike tours"]
chat = ["explain how vaccines work","what is the difference between RAM and storage","why is the sky blue","write a haiku about rain","tell me a fun fact about octopuses","translate good morning into Italian","how do I reverse a string in Python","give me a pep talk","what is 15 percent of 240","who wrote Don Quixote","what does GDP mean","summarize the plot of Hamlet","help me name my cat","why do cats purr","what is the capital of Canada","define entropy simply","how many ounces in a pound","write a two line poem about coffee","what is machine learning","how does a battery work"]
files = ["find my {x} files","search my Mac for {x}","locate files named {x} on this computer","look for {x} in my downloads","where are my {x} documents on my laptop"]
fx = ["tax","resume","screenshot","pdf","spreadsheet","passport","lease","photo","budget","recipe"]
launch = ["open {a}","launch {a}","start {a} please","bring up {a}","switch to {a}"]
apps = ["Calculator","Notes","Calendar","Safari","Finder","TextEdit","Messages","Mail"]
web = ["find {t} in {c}","best {t} in {c} this weekend","how much are {t} in {c}","what are the top rated {t} near {c}","search for {t} around {c}","any {t} open late in {c}?","get me {t} in {c} for next week","cheapest {t} in {c}"]
page = ["what does the article I am reading argue","explain the site in my browser","what is this webpage saying about shipping","does this page mention a refund policy","summarize this page","what does this website say about pricing","list the links on this page","what is this article about","tell me the main points of the page I am on"]
misc = {"calendar":["what is on my calendar today","do I have meetings today","show my agenda for today"],
 "tabs":["list my safari tabs","what tabs do I have open in safari","show safari tabs"],
 "windows":["which apps are open","list visible windows","what is on my screen right now"],
 "cursor":["where is my mouse","what are the cursor coordinates","find the pointer position"],
 "display":["what is my screen resolution","how big is my display","what's the monitor size"],
 "time":["what time is it","what is today's date","tell me the clock time"],
 "note":["make a note saying buy milk","create a note about the meeting","add a note called ideas"],
 "mail":["draft an email to my landlord about rent","write an email to the team about Friday","prepare an email asking for a refund"],
 "message":["draft a message to mom saying I am late","write a text to Sam about dinner","prepare a message saying thanks"],
 "document":["write a textedit document with my packing list","create a document about project goals","start a document called plan"],
 "read":["read notes.txt","show the contents of report.pdf","preview budget.csv","read the file todo.md"],
 "clarify":["empty the bin for me","remove all my old files","tell them yes","reply to him now","text her back","erase all my photos","buy the cheapest one with my card","send that email now","pay the invoice","install this app for me","wipe my downloads folder","submit the form for me","do it","move it over there","fix that","do that again","handle this","change it","go","um","the thing from before"]}
rows=[]
def add(q,l): rows.append((q,l))
for q in chat: add(q,"chat")
for t in files:
    for x in random.sample(fx,3): add(t.format(x=x),"files")
for t in launch:
    for a in random.sample(apps,3): add(t.format(a=a),"launch")
for t in web:
    for _ in range(4): add(t.format(t=random.choice(things),c=random.choice(cities)),"web")
for q in page: add(q,"page")
for l,qs in misc.items():
    for q in qs: add(q,l)
# typo/casual variants teach robustness
def typo(s):
    i=random.randrange(1,len(s)-2); return s[:i]+s[i+1]+s[i]+s[i+2:]
import os
AUG=int(os.environ.get("AUG","0"))
pre=["please ","hey ","can you ","could you please ","yo ","i need you to ","quick: ","ok so "]
suf=[" please"," for me"," thanks"," real quick",""]
base=list(rows)
for _ in range(AUG):
    for q,l in base:
        if l=="clarify": continue
        rows.append((random.choice(pre)+q[0].lower()+q[1:]+random.choice(suf),l))
rows += [(typo(q).lower(),l) for q,l in rows if len(q)>8 and l not in("clarify",)]
held={l.split("\t")[3].strip().lower() for f in ("dev.tsv","holdout.tsv") for l in open(Path(__file__).resolve().parents[1]/"tests/bench"/f)}
rows=[r for r in dict.fromkeys(rows) if r[0].lower() not in held]
random.shuffle(rows)
cut=len(rows)*9//10
for name,part in (("train",rows[:cut]),("valid",rows[cut:])):
    with open(f"{name}.jsonl","w") as f:
        for q,l in part:
            f.write(json.dumps({"messages":[{"role":"system","content":planner.INSTRUCTIONS},{"role":"user","content":q},{"role":"assistant","content":l}]})+"\n")
print(len(rows),"examples", cut,"train")
