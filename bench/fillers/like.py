"""Learns when a spoken "like" is only filler, from the words around it, and writes the weights WhisperMax uses.

    python3 like.py train.parquet test.parquet [../../Sources/WhisperMaxCore/FillerLikeWeights.swift]

The files are the two halves of the open data set ductai199x/dictation-to-text on Hugging Face (CC BY-SA 4.0).
Needs numpy and pyarrow. Without the last argument it only prints how well it does on the test half."""
import collections,difflib,random,re,sys
import numpy as np, pyarrow.parquet as pq
L={n:[[r["category"],r["domain"],r["dictated"],r["final_text"]] for r in pq.read_table(p,columns=["category","domain","dictated","final_text"]).to_pylist() if re.search(r"\blike\b",r["dictated"],re.I) and len(r["dictated"])<900] for n,p in zip(("train","test"),sys.argv[1:3])}
W=lambda s:re.findall(r"[A-Za-z0-9']+|[^\sA-Za-z0-9']",s)
def marks(d,f):
    """For every "like" said: was it kept in what the person meant?"""
    a,b=W(d),W(f); al,bl=[x.lower() for x in a],[x.lower() for x in b]; keep=set()
    for p,q,n in difflib.SequenceMatcher(None,al,bl,autojunk=False).get_matching_blocks(): keep|=set(range(p,p+n))
    out=[]
    for i,x in enumerate(al):
        if x!="like": continue
        near=[j for j in range(max(0,i-3),min(len(al),i+4)) if j!=i and al[j].isalnum()]
        if sum(j in keep for j in near)<len(near)-1: continue   # the text around it changed too: no telling
        out.append((i,i in keep))
    return a,out
SUF=("ing","ed","ly","er","est","tion","al","ous","ful","ive","able","ible","ic","y","s")
CL={}
for k,ws in dict(det="the a an this that these those my your our his her their its some any each every no all both another",pro="i you we he she it they me him us them who someone anyone everyone nobody people",pro2="i'm you're we're he's she's it's they're i've we've i'd i'll we'll that's there's",be="is are was were be been being am isn't aren't wasn't 's",aux="do does did don't doesn't didn't can could would should will might may must shall can't couldn't won't wouldn't shouldn't has have had having",look="look looks looked looking feel feels felt feeling sound sounds sounded sounding seem seems seemed seeming taste tastes smell smells act acts acting behave treat treats treated just more much less something anything nothing things stuff kind sort bit exactly",prep="in on at of for from to with by about into over under after before through during without between against per near until since",conj="and or but so because if when while that which where as than though although",num="one two three four five six seven eight nine ten twenty thirty hundred",neg="not never",adv="really very pretty so too totally super completely literally actually just only even still already basically maybe probably",wh="what how why where when who which",time="monday tuesday wednesday thursday friday saturday sunday today tomorrow tonight yesterday").items():
    for w in ws.split(): CL.setdefault(w,k)
def cls(w,W=None):
    l=w.lower()
    if l in CL: return CL[l]
    if re.match(r"\d",l): return "digit"
    if not l[0].isalnum(): return "mark"+l
    for s in SUF:
        if l.endswith(s) and len(l)>len(s)+2: return "-"+s+("^" if w[0].isupper() else "")
    return "^" if w[0].isupper() else "other"
def feats(a,i):
    """a: words and marks, i: where "like" is."""
    g=lambda j:a[j] if 0<=j<len(a) else "|"
    lc=int(g(i-1)==","); rc=int(g(i+1)==","); p=[g(i-1-lc),g(i-2-lc),g(i-3-lc)]; n=[g(i+1+rc),g(i+2+rc),g(i+3+rc)]; P=[cls(x) for x in p]; N=[cls(x) for x in n]; w=[x.lower() for x in p+n]
    f=[f"c{lc}{rc}",f"P{P[0]}",f"N{N[0]}",f"PN{P[0]}|{N[0]}",f"PP{P[1]}|{P[0]}",f"NN{N[0]}|{N[1]}",f"PNN{P[0]}|{N[0]}|{N[1]}",f"PPN{P[1]}|{P[0]}|{N[0]}",f"c{lc}{rc}P{P[0]}",f"c{lc}{rc}N{N[0]}",f"p2{P[1]}",f"n2{N[1]}",f"p3{P[2]}"]
    for t,x in zip(("p","p2","p3","n","n2"),(w[0],w[1],w[2],w[3],w[4])): f.append(f"{t}={x}")
    f+= [f"cap{int(a[i][0]=='L')}"]
    return f
def rows(n,cap=99999):
    out=[]
    for r in L[n][:cap]:
        a,m=marks(r[2],r[3])
        for i,keep in m: out.append((feats(a,i),0 if keep else 1," ".join(a[max(0,i-6):i])+" [like] "+" ".join(a[i+1:i+7])))
    seen=set(); o=[]
    for x in out:
        if x[2] not in seen: seen.add(x[2]); o.append(x)
    return o
def fit(tr,l2=2e-4,ep=14,mn=2,seed=0):
    c=collections.Counter(f for x in tr for f in x[0]); ix={f:k for k,(f,n) in enumerate(c.items()) if n>=mn}; ix={f:k for k,f in enumerate(ix)}; w=np.zeros(len(ix)); G=np.ones(len(ix))*1e-6; b=0.0; rng=random.Random(seed); D=[([ix[f] for f in x[0] if f in ix],x[1]) for x in tr]; avg=np.zeros(len(ix)); ab=0; k=0
    for e in range(ep):
        rng.shuffle(D)
        for f,y in D:
            z=w[f].sum()+b; g=1/(1+np.exp(-z))-y; gg=g+l2*len(D)/50*0; d=g+l2*w[f]*30; G[f]+=d*d; w[f]-=.15*d/np.sqrt(G[f]); b-=.01*g
        if e>=ep//2: avg+=w; ab+=b; k+=1
    return {f:avg[j]/k for f,j in ix.items()},ab/k
def score(m,f): return m[1]+sum(m[0].get(x,0) for x in f)
if __name__=="__main__":
    tr,te=rows("train"),rows("test"); seen={x[2] for x in tr}; te=[x for x in te if x[2] not in seen]; m=fit(tr,mn=3); m=({k:v for k,v in m[0].items() if abs(v)>=.3},m[1])
    P=[(1/(1+np.exp(-score(m,x[0]))),x[1]) for x in te]; print(len(tr),"examples to learn from,",len(te),"to test on,",sum(y for _,y in P),"of them filler")
    for t in (.5,.6,.7,.8,.9): print(f"when {t:.0%} sure: {sum(y for p,y in P if p>=t)} fillers found, {sum(1-y for p,y in P if p>=t)} real ones taken by mistake")
    if len(sys.argv)>3:
        m=fit(tr+rows("test"),mn=3); w={k:round(float(v),2) for k,v in m[0].items() if abs(v)>=.3}
        open(sys.argv[3],"w").write('extension FillerLike {\n    /// Learned by bench/fillers/like.py from the open data set ductai199x/dictation-to-text; do not edit by hand.\n    static let bias = '+str(round(float(m[1]),3))+'\n    static let learned = #"""\n'+"\n".join(f"{k}\t{v}" for k,v in sorted(w.items()))+'\n"""#\n}\n'); print(len(w),"weights written")
