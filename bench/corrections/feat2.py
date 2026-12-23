"""feat.py plus the words themselves and how each cue combines with the main signs."""
from feat import *
import feat
TOP=set("the a an my your our his her their this that i i'm i'll you he she it it's we we're they in on at to for from with by of about is are was were do does did can could will would should have has had not no yes and or but so because if when what who where why how let's let just maybe please send make get go come take put tell ask call use try add need want think know there there's then more less like all one two".split())
MAIN=("first_same","two_same","three_same","kind_same","first_near","start","aftercomma","n1","n2","n3","n4_6","n7_12","n13","overlap_none","closer_match","num_num","name_name","day_day","end_comma","end_stop","end_none","after_comma","after_stop","after_none","R_clause","R_clause_start","R_clause_notstart","last_same","last_kind_same","inner_stop")
def feats2(T,c0,c1,cue,j,e):
    f=feat.feats(T,c0,c1,cue,j,e)
    for k in MAIN:
        if k in f: f[cue+"*"+k]=f[k]
    f[cue+"*overlap"]=f.get("overlap",0); r0=bare(T[c1]); w=bare(T[j]); f["r0="+(r0 if r0 in TOP else "?")]=1.0; f["w="+(w if w in TOP else "?")]=1.0
    if j: p=bare(T[j-1]); f["p="+(p if p in TOP else "?")]=1.0
    if f.get("kind_same") and f.get("start"): f["kind*start"]=1.0
    if f.get("first_same") and f.get("start"): f["same*start"]=1.0
    short=e-c1<=4; f["short*start"]=float(short and f.get("start",0)); f["short*far"]=float(short and c0-j>4); f["short*n1"]=float(short and c0-j==1); f["short*kind"]=float(short and f.get("kind_same",0)); f["short*first"]=float(short and f.get("first_same",0)); f["short*"+cue+"*start"]=f["short*start"]
    typed=f.get("num_num") or f.get("name_name") or f.get("day_day"); f["typed*n1"]=float(bool(typed) and c0-j==1); f["typed*far"]=float(bool(typed) and c0-j>4); f["typed*"+cue+"*n1"]=f["typed*n1"]
    # the same unit follows both numbers: "12 chairs, no, 15 chairs"
    f["unit"]=float(c0-j==2 and c1+1<len(T) and bare(T[c0-1])==bare(T[c1+1]) and bare(T[c0-1])!=""); f["both_prep"]=float(bool(f.get("kind_prep_same"))); f["both_det"]=float(bool(f.get("kind_det_same"))); f["both_prep_near"]=f["both_prep"]*(c0-j<=4); f["both_det_near"]=f["both_det"]*(c0-j<=5)
    # a determiner or preposition nearer to the cue would be the better place
    B=[kind(w,False) for w in T[j+1:c0]]; k0=kind(T[c1],False); f["nearer_kind"]=float(k0 in B); f["nearer_kind*"+cue]=f["nearer_kind"]
    n=c0-j; rl=e-c1; f["len_diff"]=min(8,abs(n-rl))/8; f["len_same"]=float(n==rl); 
    return {k:v for k,v in f.items() if v}
def none2(T,c0,c1,cue,e):
    f=none_feats(T,c0,c1,cue,e); r0=bare(T[c1]); l=bare(T[c0-1]); f["Nr0="+(r0 if r0 in TOP else "?")]=1.0; f["Nl="+(l if l in TOP else "?")]=1.0; f["N_"+cue+"_r0="+(r0 if r0 in TOP else "?")]=1.0
    end=T[c0-1][-1:]; a=T[c1-1][-1:]; f["N_"+cue+"_"+("c" if end in ",-" else "s" if end in ".?!" else "n")+("c" if a=="," else "s" if a in ".:?!" else "n")]=1.0; f["N_"+cue+"_short"]=float(e-c1<=3); f["N_"+cue+"_last"]=float(e==len(T)); f["N_"+cue+"_first"]=float(c0<=2)
    # is the same word, or the same kind of word, anywhere close behind the cue?
    B=[bare(w) for w in T[max(0,c0-8):c0]]; f["N_echo"]=float(r0 in B); f["N_"+cue+"_echo"]=f["N_echo"]
    return {k:v for k,v in f.items() if v}
