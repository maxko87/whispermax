"""Spoken corrections: where is the cue, and how far back does the correction reach?"""
import re,json,difflib,sys
W=r"(?:(?:oh|uh|um|er|ah),?\s+)?"
CUES=[("rephrase",r"(?:(?:actually|sorry|wait|no),?\s+)?let me (?:rephrase|say|try|start|correct|restate|redo|put)(?: (?:that|this|it|again|over|myself|differently|another way|better|a different way|once more))*"),
("scratch",r"(?:(?:actually|no|wait|sorry),?\s+)?(?:scratch|strike) that"),
("nowait",r"no,?\s+(?:no,?\s+)?(?:wait|weight)|(?:oh,?\s+)?(?:wait|weight),?\s+no|oh,?\s+wait|hold on|no,?\s+sorry|sorry,?\s+no|my mistake|correction|oops"),
("actuallyno",r"actually,?\s+no|no,?\s+actually"),
("rather",r"or,?\s+rather"),("meant",r"i meant(?: to say)?"),("mean",r"i mean"),("makethat",r"(?:(?:no|actually|sorry|wait),?\s+)?make (?:that|it)"),
("wait",r"wait|weight"),("sorry",r"sorry|excuse me"),("actually",r"actually"),("no",r"no"),("orbare",r"rather|well")]
CRE=re.compile(r"(?<![\w'])"+W+"(?:"+"|".join(f"(?P<{n}>{p})" for n,p in CUES)+r")(?![\w'])",re.I)
DET=set("the a an my your our his her their this that these those some any no every each".split())
PREP=set("in on at to for from with by of about into over under after before between during until till since around near through against without within behind across towards toward per via".split())
PRON=set("i you he she it we they me him us them who that there i'm you're he's she's it's we're they're i've you've we've they've i'll you'll he'll she'll we'll they'll i'd you'd we'd they'd that's there's what's let's".split())
AUX=set("is are was were be been am do does did have has had can could will would should may might must shall isn't aren't wasn't weren't don't doesn't didn't haven't hasn't hadn't can't couldn't won't wouldn't shouldn't".split())
CONJ=set("and or but so because if when while that which though although unless as than then".split())
WH=set("what who where why how when which whose".split())
DAY=set("monday tuesday wednesday thursday friday saturday sunday today tomorrow tonight yesterday january february march april may june july august september october november december".split())
NUM=set("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred thousand million half quarter first second third fourth fifth".split())
def bare(w): return re.sub(r"^[^\w$€£#@/~.]+|[^\w%+#]+$","",w.lower().replace("’","'"))
def kind(w,cap_ok):
    b=bare(w)
    if not b: return "x"
    if b in DAY: return "day"
    if re.search(r"\d",b) or b in NUM: return "num"
    for s,n in ((DET,"det"),(PREP,"prep"),(PRON,"pron"),(AUX,"aux"),(CONJ,"conj"),(WH,"wh")):
        if b in s: return n
    if cap_ok and w.lstrip("\"'(")[:1].isupper(): return "name"
    if b.endswith("ing"): return "ing"
    if b.endswith("ed"): return "ed"
    if b.endswith("ly"): return "ly"
    if b.endswith("s"): return "s"
    return "word"
def near(a,b):
    if a==b: return 1.0
    if not a or not b: return 0.0
    p=list(range(len(b)+1))
    for i,x in enumerate(a,1):
        q=[i]
        for k,y in enumerate(b,1): q.append(min(p[k]+1,q[-1]+1,p[k-1]+(x!=y)))
        p=q
    return 1-p[-1]/max(len(a),len(b))
def common(a,b):
    """words the two share in the same order"""
    p=[0]*(len(b)+1)
    for x in a:
        q=[0]
        for k,y in enumerate(b,1): q.append(p[k-1]+1 if x==y and x else max(p[k],q[-1]))
        p=q
    return p[-1]
NAMES=[]
def feats(T,c0,c1,cue,j,R1):
    """T words, cue at words c0..<c1, correction replaces words j..<c0; R1: end of the sentence after the cue"""
    L=T[:c0]; R=T[c1:R1]; f={}; b=[bare(w) for w in L]; r=[bare(w) for w in R]; n=c0-j
    ks=lambda k:(k==0 or T[k-1][-1:] in ".?!"); K=[kind(w,not ks(k)) for k,w in enumerate(L)]; KR=[kind(w,k>0 or (cue in("no","sorry","wait","mean","actually","rather","nowait","meant","makethat","actuallyno","orbare") and T[c1-1][-1:] not in ".?!")) for k,w in enumerate(R[:12])]
    end=L[-1][-1:]; f["cue_"+cue]=1; f["end_comma"]=end in ",-"; f["end_stop"]=end in ".?!"; f["end_none"]=end not in ",-.?!"
    a=T[c1-1][-1:]; f["after_comma"]=a==","; f["after_stop"]=a in ".:?!"; f["after_none"]=a not in ",.:?!"
    f["n1"]=n==1; f["n2"]=n==2; f["n3"]=n==3; f["n4_6"]=4<=n<=6; f["n7_12"]=7<=n<=12; f["n13"]=n>12; f["logn"]=__import__("math").log(n)
    f["start"]=ks(j); f["aftercomma"]=(not ks(j)) and T[j-1][-1:]==","; f["inner_stop"]=sum(w[-1:] in ".?!" for w in L[j:-1]); f["inner_comma"]=sum(w[-1:]=="," for w in L[j:-1])
    f["first_same"]=b[j]==r[0] and b[j]!=""; f["first_same_long"]=f["first_same"] and K[j] in("word","name","s","ed","ing","num"); f["two_same"]=len(r)>1 and n>1 and b[j:j+2]==r[:2]; f["three_same"]=len(r)>2 and n>2 and b[j:j+3]==r[:3]
    f["first_near"]=near(b[j],r[0])>=.5 and not f["first_same"]; f["last_same"]=n>1 and b[-1] in r[max(0,n-3):n+3] and b[-1]!=""
    f["kind_same"]=K[j]==KR[0]; f["kind_"+K[j]+"_same"]=K[j]==KR[0]; f["kinds2"]=n>1 and len(KR)>1 and K[j:j+2]==KR[:2]
    f["R_"+KR[0]]=1; f["Lj_"+K[j]]=1
    if j: f["prev_"+K[j-1]]=1; f["prev_eq_r0"]=b[j-1]==r[0]
    m=common(b[j:],r[:n+4]); f["overlap"]=m/n; f["overlap_cnt"]=min(m,6)/6; f["overlap_none"]=m==0
    f["later_match"]=max((1 for q in range(j) if b[q]==r[0] and len(r)>1 and q+1<len(b) and b[q+1]==r[1]),default=0)
    f["closer_match"]=any(b[q]==r[0] for q in range(j+1,c0)); f["Rlen_short"]=len(R)<=3; f["Rlen_long"]=len(R)>=9; f["n_vs_R"]=min(1,n/len(R)); f["n_gt_R"]=n>len(R)
    f["R_clause"]=KR[0] in("pron","wh") or (len(KR)>1 and "aux" in KR[:4]); f["R_clause_start"]=f["R_clause"] and f["start"]; f["R_clause_notstart"]=f["R_clause"] and not f["start"]
    f["last_kind_same"]=K[-1]==KR[min(n,len(KR))-1]; f["num_num"]=K[-1]=="num" and KR[0]=="num"; f["name_name"]=K[-1]=="name" and KR[0]=="name"; f["day_day"]=K[-1]=="day" and KR[0]=="day"
    for q in ("no","sorry","actually","mean","wait","orbare"):
        if cue==q: f["weak_overlap"]=f["overlap"]; f["weak_same"]=f["first_same"]; f["weak_commas"]=f["end_comma"] and f["after_comma"]; f["weak_kind"]=f["kind_same"]; f["weak_nocomma"]=f["end_none"]
    if cue in("scratch","rephrase"): f["strong_start"]=f["start"]; f["strong_same"]=f["first_same"]; f["strong_overlap"]=f["overlap"]
    return {k:float(v) for k,v in f.items() if v}
def none_feats(T,c0,c1,cue,R1):
    L=T[:c0]; R=T[c1:R1]; f={"N":1,"N_"+cue:1}; e=L[-1][-1:]; a=T[c1-1][-1:]; f["N_comma"]=e in ",-"; f["N_stop"]=e in ".?!"; f["N_none"]=e not in ",-.?!"; f["N_after_comma"]=a==","; f["N_after_none"]=a not in ",.:?!"
    f["N_"+cue+"_nocomma"]=e not in ",-.?!"; f["N_"+cue+"_after"]=a not in ",.:?!"; f["N_question"]=e=="?"; f["N_Rlong"]=len(R)>=9; k=kind(R[0],False); f["N_R_"+k]=1; f["N_"+cue+"_R_"+k]=1; b0=bare(L[-1]); f["N_L_"+kind(L[-1],True)]=1
    return {k:float(v) for k,v in f.items() if v}
LITERAL=set("what which who whom how did do does don't didn't doesn't not that's if know because when things to".split())
def cues(text):
    """(word index of cue start, end, cue name) with something before and after it"""
    T=text.split(); pos=[]; p=0
    for w in T: p=text.index(w,p); pos.append(p); p+=len(w)
    out=[]
    for m in CRE.finditer(text):
        s=next((k for k,q in enumerate(pos) if q==m.start()),None); e=next((k for k in range(len(T)) if pos[k]+len(T[k])>=m.end()),None)
        if s is None or not s or e is None or e+1>=len(T): continue
        name=m.lastgroup; before=bare(T[s-1]); stop=T[s-1][-1:] in ",.?!-"
        # "you know what I mean", "don't scratch that", "no, no, no": the words are meant
        if name in("mean","meant") and before in LITERAL: continue
        if name in("scratch","rephrase","makethat","nowait") and not stop and (before in AUX or before in PRON or before in DET or before in PREP or before in("to","please","not","never","just","and","then","let","there's")): continue
        if name in("no","wait","sorry","orbare") and not stop and (before in AUX or before in DET or before in PREP or before in("to","please","not","very","so","really","there","say","said","says","and","or")): continue
        said=bare(T[e])
        if not stop and (said in("correction","weight","oops","on") or name in("wait","actually")): continue
        if bare(T[e+1]) in("no","nope"): continue
        if name=="rephrase" and said not in("rephrase","that","this","it","again","over","differently","better","way","more","myself") and T[e][-1:] not in ",.:?!": continue
        if name in("no","nowait","wait") and all(bare(w) in("no","oh","yes","yeah","nope","wait") for w in T[:s]): continue
        out.append((s,e+1,name))
    return T,out
def sentence_end(T,c1):
    for k in range(c1,len(T)):
        if T[k][-1:] in ".?!" and not re.match(r"^[A-Za-z]\.|.*\b[ap]\.m\.$",T[k]): return k+1
    return len(T)
def options(T,c0):
    """how far back it may reach: at most 30 words, at most into the sentence before"""
    stops=0; o=[]
    for j in range(c0-1,max(-1,c0-31),-1):
        o.append(j)
        if j and T[j-1][-1:] in ".?!":
            stops+=1
            if stops>=2: break
    return o
def join(T,j,c1):
    A,B=T[:j],T[c1:]
    if not B: return A
    B=B[:]
    if j==0 or T[j-1][-1:] in ".?!": B[0]=B[0][:1].upper()+B[0][1:]
    elif B[0][:1].isupper() and T[c1-1][-1:] in ".:?!" and kind(B[0],False) in("det","prep","pron","aux","conj","wh") and bare(B[0])!="i" and not bare(B[0]).startswith("i'"): B[0]=B[0][:1].lower()+B[0][1:]
    return A+B
