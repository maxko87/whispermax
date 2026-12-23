"""Learns the weights in Sources/WhisperMaxCore/SpokenCorrectionWeights.swift. See README.md."""
import json,sys,re,numpy as np,collections,math,random,multiprocessing as mp
from scipy.sparse import csr_matrix; from scipy.optimize import minimize
from feat2 import *

def loose(s): return re.sub(r"[^a-z0-9]+"," ",s.lower().replace("'","").replace("’","")).split()
def lev(a,b):
    p=list(range(len(b)+1))
    for i,x in enumerate(a,1):
        q=[i]
        for k,y in enumerate(b,1): q.append(min(p[k]+1,q[-1]+1,p[k-1]+(x!=y)))
        p=q
    return p[-1]
def label(r):
    """which words each correction in the text replaces: the choice that brings it closest to what was meant"""
    i,x,y=r; T,C=cues(x); Y=loose(y); base=lev(loose(x),Y) if C else 0; o=[]
    for c0,c1,name in C:
        S=[(lev(loose(" ".join(join(T,j,c1))),Y),c0-j,j) for j in options(T,c0)]; d,_,j=min(S)
        drop=lev(loose(" ".join(T[:c0]+T[c1:])),Y)   # only the cue itself goes
        o.append([c0,c1,name,j if d<base and d<=drop else -1,base,d,drop])
    return [i,x,y,o] if o else None
def rows(p):
    T,c0,c1,name,j,kind=p; e=sentence_end(T,c1); O=options(T,c0); return [none2(T,c0,c1,name,e)]+[feats2(T,c0,c1,name,q,e) for q in O],(0 if j<0 else 1+O.index(j) if j in O else -1)
def pairs(X,Y):
    P=[]
    for i,x,y,C in X:
        T=x.split(); P+=[(T,c[0],c[1],c[2],c[3],"heard") for c in C]
    for y in Y: T,C=cues(y); P+=[(T,a,b,n,-1,"plain") for a,b,n in C]
    return P
def matrix(R,V,grow):
    d=[];ix=[];pt=[0];Y=[];S=[0]
    for F,g in R:
        for f in F:
            for k,v in f.items():
                if k not in V:
                    if not grow: continue
                    V[k]=len(V)
                ix.append(V[k]); d.append(v)
            pt.append(len(ix))
        Y.append(g); S.append(len(pt)-1)
    return csr_matrix((np.array(d,np.float32),np.array(ix,np.int32),np.array(pt)),shape=(len(pt)-1,len(V))),np.array(Y),np.array(S)
def fit(M,Y,S,w,l2,it=200):
    ok=Y>=0; W=w*ok; g=np.repeat(np.arange(len(Y)),np.diff(S)); gold=S[:-1]+np.maximum(Y,0); MT=M.T.tocsr()
    def f(b):
        z=M@b; mx=np.maximum.reduceat(z,S[:-1]); e=np.exp(z-mx[g]); s=np.add.reduceat(e,S[:-1]); L=(W*(np.log(s)+mx-z[gold])).sum()+l2/2*(b@b); r=e/s[g]*W[g]; r[gold]-=W; return L,MT@r+l2*b
    return minimize(f,np.zeros(M.shape[1]),jac=True,method="L-BFGS-B",options={"maxiter":it}).x
if __name__=="__main__":
    random.seed(1)
    import pyarrow.parquet as pq   # train.parquet from huggingface.co/datasets/ductai199x/dictation-to-text (CC BY-SA 4.0)
    L=pq.read_table(sys.argv[1],columns=["id","dictated","final_text"]).to_pylist()
    with mp.Pool() as p: X=[z for z in p.imap(label,[(x["id"],x["dictated"],x["final_text"]) for x in L if CRE.search(x["dictated"])],chunksize=60) if z]
    G={"x":X,"y":[x["final_text"] for x in L if CRE.search(x["final_text"])]}; P=pairs([(i,x,y,C) for i,x,y,C in G["x"]],G["y"]); known={}
    # the cue rules changed since the examples were labelled: keep only cues that still count
    Q=[]
    for p in P:
        k=id(p[0]); 
        if k not in known: known[k]={(a,b) for a,b,_ in cues(" ".join(p[0]))[1]}
        if (p[1],p[2]) in known[k]: Q.append(p)
    P=Q; m=json.load(open("made.json")); 
    for x,y,j in m["x"]:
        T,C=cues(x); C=[c for c in C if c[0]>j]
        if C: P.append((T,*C[0],j,"made"))
    for y in m["y"]: T,C=cues(y); P+=[(T,a,b,n,-1,"madeplain") for a,b,n in C]
    random.shuffle(P); print(len(P),"cues to learn from",flush=True)
    with mp.Pool() as p: R=p.map(rows,P,chunksize=200)
    V={}; M,Y,S=matrix(R,V,True); keep=np.asarray((M!=0).sum(0)).ravel()>=20; names=[k for k,v in sorted(V.items(),key=lambda x:x[1])]; M=M[:,np.flatnonzero(keep)]; names=[n for n,k in zip(names,keep) if k]; print(M.shape,flush=True)
    w=np.array([{"plain":3.0,"madeplain":1.5,"made":.6}.get(x[5],1.0) for x in P]); b=fit(M,Y,S,w,2.0); json.dump({n:round(float(x),4) for n,x in zip(names,b) if abs(x)>.004},open("weights.json","w")); print("done",sum(abs(b)>.004),"numbers")
    W=json.load(open("weights.json")); 
    open("../../Sources/WhisperMaxCore/SpokenCorrectionWeights.swift","w").write(o)
