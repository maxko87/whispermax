"""Short everyday corrections, put together from lists. Written without looking at the wording of the spoken test set."""
import random,json
R=random.Random(7); c=R.choice
DAY="Monday Tuesday Wednesday Thursday Friday Saturday Sunday".split(); MON="January February March April May June July August September October November December".split()
NAME="Olivia Marcus Priyanka Hassan Beth Greg Lucia Tobias Nadia Felix Joanna Rohan Ines Caleb Mei Victor Greta Omar Paula Simon Keisha Anton Ruth Dev Celeste Hugo".split(); CITY=["Denver","Boston","Lyon","Osaka","Austin","Porto","Toronto","Leeds","Chicago","New Orleans","Santa Fe","Kansas City"]
NOUN="invoice laptop charger sofa ladder report printer jacket suitcase bicycle lamp drill recipe notebook projector blender tent kettle poster camera".split(); PLACE="kitchen garage lobby warehouse cafeteria attic studio gym rooftop pharmacy bakery museum hotel clinic".split(); ADJ="red green old new smaller larger blue black wooden spare second first grey".split()
UNIT="boxes tickets people pages hours days weeks bottles copies slides meters litres seats plates orders stickers".split(); VERB=["call","email","text","visit","invite","pay","thank","remind","interview","replace","repair","sell","rent","paint","clean","print","scan","ship","order","cancel","approve","reject","review","test"]
W="two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen eighteen twenty thirty forty fifty sixty".split()
def num(): return c([lambda:c(W),lambda:str(R.randint(2,99)),lambda:str(R.randint(2,40))])()
def time(): h=R.randint(1,12); return c([f"{h}",f"{h}:{c(['15','30','45','10','20'])}",f"{h} p.m.",f"{h} a.m.",f"{h}:30 p.m.",f"{h} o'clock",c(W[:10])])
def two(f):
    a=f(); b=f()
    while b==a: b=f()
    return a,b
def np(): return "the "+c([c(NOUN),c(ADJ)+" "+c(NOUN),c(PLACE)])
def pp(): return c([c(["in","at","near","behind","to","from"])+" the "+c(PLACE),"on "+c(DAY),"at "+time(),"in "+c(CITY),"after "+c(["lunch","dinner","work","the meeting"]),"before "+c(["noon","breakfast","the call"]),"in the "+c(["morning","evening","afternoon"])])
def cue(strong=False):
    k=c(["no,","no,","sorry,","sorry,","actually","actually,","I mean","I mean,","no wait,","wait, no,","no, sorry,","or rather","or rather,","make that","scratch that,","correction,","no, actually,","actually no,","wait,","oh wait,","sorry, I meant","I meant","actually, make that"])
    return c([",",",",",",",","."])+" "+k if not strong else ", "+k
T=[lambda:("Let's meet on {} "+c(["for coffee","with the team","at my place",""]),two(lambda:c(DAY))),lambda:("The class moves to {}"+c([""," this year"]),two(lambda:c(MON))),lambda:("I need {} "+c(["by tonight","for the party","","for the trip"]),(lambda u,p:(p[0]+" "+u,p[1]+c([" "+u,""])))(c(UNIT),two(num))),
lambda:(c(["We start at {}","The bus comes at {}","Wake me at {}","Our table is booked for {}","Doors open at {} for members"]),two(time)),lambda:(c(["{} is bringing the drinks","Please ask {} about the budget","I gave it to {} yesterday","Give {} a ring","Is {} coming too?","My manager is {}","This one is for {}"]),two(lambda:c(NAME))),
lambda:(c(["We fly to {} next week","She grew up in {}","The office in {} is closed","I'm driving from {} tonight","Book a hotel in {}"]),two(lambda:c(CITY))),lambda:(c(["Bring {} with you","Can you move {} for me?","I left {} there","He wants {} back","Put {} away","Have you seen {}?","We're selling {} this month"]),two(np)),
lambda:(c(["I'll wait {}","She parked {}","We're having the party {}","Leave it {} please","The keys are {}","He works {} now"]),two(pp)),lambda:("Could you {} "+c(["the contractor?","our landlord?","the new tenants?","everything on this list?","those chairs?"]),two(lambda:c(VERB))),lambda:("We should {} "+c(["the old one","all of them","the neighbours first","the first batch"]),two(lambda:c(VERB))),
lambda:("It costs {} "+c(["a month","per person","","in total"]),two(lambda:"$"+str(R.randint(3,900)))),lambda:("I've been here for {} already",(lambda u,p:(p[0]+" "+u,p[1]+" "+u))(c(["years","months","weeks","days"]),two(num))),lambda:("Turn to page {} and read it out",two(num)),lambda:("My room is number {}",two(lambda:str(R.randint(100,900)))),
lambda:("Tell {} that dinner is ready",two(lambda:c(NAME))),lambda:("Order {} for the office",(lambda n,a:(a[0]+" "+n,a[1]+" "+n))(c(UNIT),two(num)))]
def lead(): return c(["","","","","Hey, ","Okay, ","Quick note. ","One more thing. ","Thanks for the help. ","I checked with the team. ","So ","And "])
def tail(): return c(["","","","", " Let me know if that works."," Thanks!"," I'll be there."," Can you confirm?"])
def low(s,l): return s if not l or l.rstrip()[-1:] in ".!" else (s if s.split()[0] in("I","I'll","I've","I'm") or s.split()[0] in NAME or s.startswith("{") else s[0].lower()+s[1:])
def make():
    t,(a,b)=c(T)(); t=low(t.strip(),L:=lead()); q="" if t[-1:]=="?" else "."; k=cue(); i=t.index("{}"); again=""
    # sometimes a word or two in front is said again
    w=t[:i].split()
    if w and R.random()<.3: again=" ".join(w[-R.randint(1,min(3,len(w))):])+" "; again=again if again.split()[0] in("I","I'll","I've") else again[0].lower()+again[1:]
    x=t[:i]+a+k+" "+again+b; rest=t[i+2:]
    if rest and R.random()<.4 and rest[:1]==" ": rest=","+rest
    if k[0]==".": x=t[:i]+a+k[:2]+k[2:3].upper()+k[3:]+" "+again+b
    x=L+x+rest+q+tail(); y=L+t[:i]+b+t[i+2:]+q+tail()
    return x,y,L+t[:i],(a+k).split(),again
def example():
    x,y,pre,_,again=make(); return x,y,len(pre.split())-len(again.split())
# the same words meant as they are
N=[lambda:f"Sorry, {c(NAME)}, I can't make it on {c(DAY)}.",lambda:f"I'm so sorry, {c(NAME)} told me what happened.",lambda:f"Is it {c(DAY)} or {c(DAY)}? No, I haven't checked.",lambda:f"There were no {c(UNIT)} left, no, not even one.",lambda:f"We have {num()} {c(UNIT)} and no {c(UNIT)}.",lambda:f"Wait, {c(NAME)} is in {c(CITY)}?",lambda:f"Please wait {pp()}, I'll be quick.",lambda:f"I actually like {np()}.",lambda:f"It's cold, actually, so bring {np()}.",lambda:f"{c(NAME)} said no, so ask {c(NAME)}.",lambda:f"Do you want {np()} or not? No, thanks.",
lambda:f"I mean, {np()} is fine too.",lambda:f"She likes {c(CITY)}, I mean she really likes it.",lambda:f"Make that {c(NOUN)} work before {c(DAY)}.",lambda:f"I'd rather meet {pp()} than {pp()}.",lambda:f"No, {c(NAME)}, {np()} is mine.",lambda:f"Yes or no, {c(NAME)}?",lambda:f"Thanks {c(NAME)}, sorry for the delay, I'll send {np()} on {c(DAY)}.",lambda:f"He asked for {np()}, no more and no less.",lambda:f"Not {c(DAY)}, no, that won't work for me.",lambda:f"The answer is no, {np()} stays {pp()}.",lambda:f"We waited, no one came, and we left {pp()}.",
lambda:f"Hi {c(NAME)}, sorry I missed your call.",lambda:f"I can't on {c(DAY)}, sorry, but {c(DAY)} works.",lambda:f"We could go {pp()}, or, actually, do you have a better idea?",lambda:f"I have {num()} {c(UNIT)}, no {c(NOUN)}, and no idea what to do.",lambda:f"Oh no, {np()} broke again.",lambda:f"No worries, {c(NAME)}, take your time.",lambda:f"It was {c(NAME)}, wasn't it? No, it was {c(NAME)}.",lambda:f"Did you mean {np()}? Sorry, I only saw {np()}."]
if __name__=="__main__":
    o={"x":[example() for _ in range(9000)],"y":[c(N)() for _ in range(3000)]}; json.dump(o,open("made.json","w"))
    for a in R.sample(o["x"],14): print(a)
