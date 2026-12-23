"""Compares what the app typed with the acceptable answers. Usage: judge.py OUT.txt [show CATEGORY-PREFIX]"""
import re,sys,json,collections
import os; HERE=os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0,os.path.dirname(HERE)); from normalize import normalize
C=json.load(open(os.path.join(HERE,"cases.json")))
def read(p):
    o={};k=None
    for l in open(p,encoding="utf-8",errors="replace"):
        m=re.match(r"(\S+)\.(?:wav|flac|mp3|m4a)\t([\d.]+)s audio",l)
        if m: k=m[1]; o[k]={"sec":float(m[2]),"raw":"","text":""}; f=None
        elif l.startswith("  raw ") and k: o[k]["raw"]=l[6:].rstrip("\n"); f="raw"
        elif l.startswith("  → ") and k: o[k]["text"]=l[4:].rstrip("\n"); f="text"
        elif k and f: o[k][f]+="\n"+l.rstrip("\n")
    return o
NUM={w:str(i) for i,w in enumerate("zero one two three four five six seven eight nine ten eleven twelve".split())}
def plain(s):
    s=s.lower().replace("’","'").replace("–","-").replace("—","-").replace("“",'"').replace("”",'"')
    s=re.sub(r"\b([ap])\.m\b\.?",r"\1m",s); s=re.sub(r"(\d) ([ap]m)\b",r"\1\2",s); s=re.sub(r"\b(mr|mrs|ms|dr|prof|st|vs|etc)\.",r"\1",s)
    s=re.sub(r":00([ap]m)",r"\1",s); s=re.sub(r"(?<=\d),(?=\d{3})","",s); s=re.sub(r"[.!?,;:\"]+(?=\s|$)","",s); s=re.sub(r"(^|\s)[\"(]+",r"\1",s); s=re.sub(r"(?<=[a-z])-(?=[a-z])"," ",s); s=re.sub(r"\bok\b","okay",s)
    return " ".join(NUM.get(w,w) for w in s.split())
def right(t,x): return plain(t) in {plain(o) for o in x["ok"]+[x["ok"][0]]} or (not re.search(r"[/@_\\]|\w\.\w|--",t+x["ok"][0]) and any(normalize(t)==normalize(o) and normalize(o) for o in x["ok"]))
if __name__=="__main__":
    if len(sys.argv)>2 and sys.argv[2]=="show": del sys.argv[2]   # "judge.py OUT.txt show numbers", as the README says
    O=read(sys.argv[1]); by=collections.defaultdict(list)
    for k,o in O.items():
        i=k.rsplit("-",1)[0]; o["ok"]=right(o["text"],C[i]); by[i].append((k,o))
    if len(sys.argv)<3:
        g=collections.defaultdict(lambda:[0,0,0,0])
        for i,L in by.items():
            a=g[i.split("-")[0]]; n=sum(o["ok"] for _,o in L); a[0]+=len(L); a[1]+=n; a[2]+=1; a[3]+=n==0
        for f,a in g.items(): print(f"{f:12s} recordings right {a[1]}/{a[0]} = {a[1]/a[0]:.0%}   cases wrong in every voice {a[3]}/{a[2]}")
    else:
        for i,L in sorted(by.items()):
            if not i.startswith(sys.argv[2]) or all(o["ok"] for _,o in L): continue
            n=sum(o["ok"] for _,o in L)
            if n and len(sys.argv)<5 and len(sys.argv)>3: continue
            print(f"{i} [{n}/{len(L)}] {C[i]['say'][:170]}\n      want: {C[i]['ok'][0][:170]}")
            for t,c in collections.Counter((o["text"],o["raw"] if o["raw"].strip()!=o["text"].strip() else "") for _,o in L if not o["ok"]).items(): print("      got: "+t[0][:170]+(f"   <raw {t[1][:120]}>" if t[1] else ""))
