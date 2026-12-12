"""Assemble 24 fps footage from --lab --thermal --clip. No desktop or audio capture.
Pass paths to the retained game log, original screenshots and bold TrueType font.
Requires ffmpeg with drawtext. Creates previews/GridCrew_Tyres.mp4.
"""
import argparse
import re
import subprocess
from collections import defaultdict
from pathlib import Path

root=Path(__file__).resolve().parents[1]
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('log',type=Path)
parser.add_argument('screenshots',type=Path)
parser.add_argument('font',type=Path)
args=parser.parse_args()
assert args.font.is_file()
font=args.font.resolve().as_posix().replace(':',r'\:')
assert "'" not in font
log=args.log.read_text(encoding='utf-8-sig',errors='replace')
assert 'gcHeat| DONE etkc' in log
written=set(re.findall(r"Saved screenshot 'screenshots/(gc_heat_view_\d+)\.jpg'",log))
cuts=defaultdict(list)
for name,cut,t in re.findall(r'gcFilm\| (gc_heat_view_\d+) (\d+) ([\d.]+)',log):
    if name not in written: continue
    pic=args.screenshots/(name+'.jpg')
    assert pic.is_file() and pic.stat().st_size>5000
    cuts[int(cut)].append((float(t),pic))
parts=[
    (1,-48,None,'01','Разгон на Medium','Холодный старт'),
    (2,-98,None,'02','Правый поворот','Нагрузка на левые колёса'),
    (3,-86,None,'03','Смена направления','Нагрев правой стороны'),
    (4,1,None,'04','Торможение с блокировкой','Перегрев и плоские пятна'),
    (5,0,22,'04','Торможение с блокировкой','Перегрев и плоские пятна'),
    (6,1,-1,'05','Температурная карта','Три зоны на каждом колесе'),
    (7,12,-2,'06','Пит-стоп GT','Замена левой стороны на Soft'),
    (8,2,None,'07','Новые слики','Термочехлы до 70 °C'),
    (9,0,None,'07','Новые слики','Термочехлы до 70 °C'),
    (10,2,-1,'08','После замены','Слева Soft  /  справа Medium')]
frames=[]
captions=[]
for cut,first,end,index,title,context in parts:
    assert len(cuts[cut])>25
    samples=cuts[cut][first:end]
    t0,t1=samples[0][0],samples[-1][0]
    assert max(b[0]-a[0] for a,b in zip(samples,samples[1:]))<.17
    start=len(frames)
    for i in range(round((t1-t0)*24)+1):
        frames.append(min(samples,key=lambda item:abs(item[0]-(t0+i/24)))[1])
    captions.append((start,len(frames)-1,index,title,context))
def label(text,x,y,size,colour,when=''):
    show=",enable='between(n,%d,%d)'"%when if when else ''
    return f"drawtext=fontfile='{font}':text='{text}':x={x}:y={y}:fontsize={size}:fontcolor={colour}"+show.replace(',enable',':enable')
filters=['drawbox=x=0:y=0:w=iw:h=51:color=0x0e1925:t=fill',
         'drawbox=x=18:y=13:w=4:h=25:color=0xff6435:t=fill',
         label('GRIDCREW',33,14,21,'0xffffff'),label('0.6',158,16,17,'0xa2b4c6')]
for start,end,index,title,context in captions:
    limits=(start,end)
    filters.extend([label(index,224,13,22,'0xff7748',limits),label(title,273,13,22,'0xf5f8fb',limits),
                    label(context,'w-tw-25',15,18,'0xaed1ea',limits)])
# A windowed game can capture an odd width or height. Keep the HUD pixel-perfect.
filters.extend(['pad=ceil(iw/2)*2:ceil(ih/2)*2:0:0','format=yuv420p'])
out=root/'previews'/'GridCrew_Tyres.mp4'
out.parent.mkdir(exist_ok=True)
args=['ffmpeg','-hide_banner','-v','error','-y','-f','image2pipe','-framerate','24','-vcodec','mjpeg','-i','-',
      '-an','-map_metadata','-1','-vf',','.join(filters),'-threads','4','-c:v','libx264','-preset','medium',
      '-crf','17','-movflags','+faststart',str(out)]
with subprocess.Popen(args,stdin=subprocess.PIPE) as proc:
    for frame in frames:
        proc.stdin.write(frame.read_bytes())
    proc.stdin.close()
    if proc.wait(): raise SystemExit('ffmpeg failed')
print(len(frames),'frames,',round(len(frames)/24,2),'seconds,',out.stat().st_size,'bytes')
