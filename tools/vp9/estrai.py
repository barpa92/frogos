import re,sys
L=open(sys.argv[1]).read().split('\n')
out=[];seen=set()
i=0
while i<len(L):
    l=L[i]
    m=re.match(r'^\s*([a-z][a-z_0-9]*)\s*(\[.*)$',l)
    if m and ('{' in l or (i+1<len(L) and L[i+1].strip().startswith('[') and '{' in L[i+1])):
        name=m.group(1)
        # collect text until braces balance
        txt=l
        j=i
        while txt.count('{')==0 or txt.count('{')!=txt.count('}'):
            j+=1; txt+='\n'+L[j]
        i=j
        if name in seen or '=' not in txt: i+=1; continue
        seen.add(name)
        txt=re.sub(r'//[^\n]*','',txt)
        txt=txt.strip()
        out.append('static const int '+txt+';')
    i+=1
open(sys.argv[2],'w').write('\n'.join(out)+'\n')
print(len(seen),sorted(seen))
