import sys
from PIL import Image, ImageDraw, ImageFont
src,dst=sys.argv[1],sys.argv[2]
names={'A':'quien-rompio-todo','B':'terminal','C':'inventario','D':'receta','E':'logros','F':'cavar-hondo'}
W,H=800,450; pad=30
sheet=Image.new('RGB',(2*W+3*pad,3*(H+50)+pad),'#0f172a'); d=ImageDraw.Draw(sheet)
f=ImageFont.truetype('/usr/share/fonts/truetype/google-fonts/Poppins-Bold.ttf',26)
for idx,(k,n) in enumerate(names.items()):
    im=Image.open(f'{src}/{k}.png'); x=pad+(idx%2)*(W+pad); y=pad+(idx//2)*(H+50)
    sheet.paste(im.resize((W,H),Image.LANCZOS),(x,y)); d.text((x,y+H+6),f'{k} · {n}',fill='white',font=f)
sheet.save(dst)
