"""Flat 1 km oval for BeamNG's Small Grid. No map files are replaced."""
from pathlib import Path
import math
import json

root=Path(__file__).resolve().parents[1]
def pt(x,y): return [round(x,4),round(y,4),0]
def gate(x,y,dx=1,dy=0,width=18,**attrs):
    return {'pos':pt(x,y),'dir':pt(dx,dy),'width':width,**attrs}

t={'version':1,'name':'GridCrew · Овал 1000','level':'smallgrid','width':18,'limit':60}
r=80
half=(1000-2*math.pi*r)/4
length=2*half+math.pi*r
def at(d):
    axis=1
    if d>=length:
        d-=length
        axis=-1
    if d<=half:
        x,y,a=d,-r,0
    elif d>=length-half:
        x,y,a=length-d,r,math.pi
    else:
        a=(d-half)/r
        x,y=half+r*math.sin(a),-r*math.cos(a)
    return gate(axis*x,axis*y,axis*math.cos(a),axis*math.sin(a))
t['route']=[at(i*5)['pos'] for i in range(200)]
t['safety']=t['route']
t['gates']=[at(i*1000/12) for i in range(12)]
# A car on the entry or exit taper passes 11 m inside the racing line
# at 83 m. Put both timing lines before the two paths diverge.
t['gates'][1]=at(114)
t['gates'][-1]=at(886)
for i in [4,8]: t['gates'][i]['sector']=True
t['restart']=at(970)
t['grid']=[gate(-9-i*6,-80+(2 if i%2 else -2),width=4) for i in range(12)]
t['pitLine']=[pt(-120,-80),pt(-112,-79),pt(-100,-74),pt(-91,-70),pt(-80,-68)]
t['pitLine']+=[pt(i,-68) for i in range(-75,80,5)]
t['pitLine']+=[pt(80,-68),pt(91,-70),pt(100,-74),pt(112,-79),pt(120,-80)]
t['pitIn']=gate(-77,-68,width=8)
t['pitOut']=gate(77,-68,width=8)
t['boxes']=[gate(-55+10*i,-64.7,width=4,team=i+1) for i in range(12)]
(root/'client/gridcrew/oval.json').write_text(json.dumps(t,ensure_ascii=False,separators=(',',':'))+'\n',encoding='utf8')
