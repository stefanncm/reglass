import sys,glob,os,io,base64
from PIL import Image,ImageDraw
d=sys.argv[1]; fs=sorted(glob.glob(d+'/*.png'),key=os.path.getmtime); W=300;n=6;z=Image.open(fs[0]).size;H=W*z[1]//z[0]
for k in range(0,len(fs),12):
    g=fs[k:k+12]; im=Image.new('RGB',(n*(W+6),2*(H+18)),(90,90,90)); dr=ImageDraw.Draw(im)
    for i,f in enumerate(g):
        x,y=(i%n)*(W+6),(i//n)*(H+18); im.paste(Image.open(f).convert('RGB').resize((W,H),1),(x,y+16)); dr.text((x+4,y+2),os.path.basename(f)[:-4],fill='white')
    b=io.BytesIO(); im.save(b,'JPEG',quality=78); s=base64.b64encode(b.getvalue()).decode()
    print('SHEET',k//12)
    for j in range(0,len(s),4000): print('B64',k//12,s[j:j+4000])
