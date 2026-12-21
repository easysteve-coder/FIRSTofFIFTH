import struct
def vlq(d,i):
    v=0
    while True:
        b=d[i]; i+=1; v=(v<<7)|(b&0x7f)
        if b<0x80: return v,i
def read(path):
    d=open(path,'rb').read()
    assert d[:4]==b'MThd'
    fmt,ntr,div=struct.unpack('>HHH',d[8:14]); i=14
    notes=[]; tempos=[]
    for _ in range(ntr):
        assert d[i:i+4]==b'MTrk'; ln=struct.unpack('>I',d[i+4:i+8])[0]; j=i+8; end=j+ln; t=0; st=0
        while j<end:
            dt,j=vlq(d,j); t+=dt; b=d[j]
            if b==0xFF:
                typ=d[j+1]; l,k=vlq(d,j+2)
                if typ==0x51: tempos.append((t,int.from_bytes(d[k:k+3],'big')))
                j=k+l; st=0
            elif b in (0xF0,0xF7):
                l,k=vlq(d,j+1); j=k+l; st=0
            else:
                if b&0x80: st=b; j+=1
                hi=st&0xF0
                if hi in (0xC0,0xD0): a=d[j]; j+=1
                else:
                    a,c=d[j],d[j+1]; j+=2
                    if hi==0x90 and c>0: notes.append((t,a,c))
        i=end
    return div,tempos,sorted(notes)
