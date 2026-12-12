"""Assemble the continuous, original Hirochi capture from --lab --approach --clip.
The sound is reconstructed from the mod's spatial game events and mono samples.
Desktop audio, the game's music and external tracks are never recorded.
Requires ffmpeg and NumPy. Keep the isolated profile until assembly finishes.
"""
from pathlib import Path
import subprocess,re,wave,sys,json
import numpy as np
root=Path(__file__).resolve().parents[1]
src=root/'GridTest/current/screenshots'
lab=root/'.lab'
output=root/'previews/GridCrew.mp4'
output.parent.mkdir(exist_ok=True)
data=(src.parent/'beamng.log').read_text(encoding='utf-8-sig',errors='replace')
records=[l.split('gcLane| ',1)[1] for l in data.splitlines() if 'gcLane| ' in l]
summary=json.loads(next(l[8:] for l in records if l.startswith('SUMMARY ')))
assert summary['gap']==0 and summary['ahead']>1.5
# Screenshot writing is asynchronous. Include only completed files from
# the current run. Use the actual simulation timestamps for a CFR encode.
frames=[]
index=6000
written=set(re.findall(r"Saved screenshot 'screenshots/(gc_movie_\d+)\.jpg'",data))
for line in records:
    if line.startswith('FRAME '):
        _,name,t=line.split()
        assert name=='gc_movie_'+str(index)
        index+=1
        if name not in written:continue
        pic=src/(name+'.jpg')
        assert pic.exists() and pic.stat().st_size>5000
        frames.append((float(t),pic))
sounds=[]
for l in data.splitlines():
    if 'gcLaneMix| ' not in l:continue
    t,name,vol,pitch,dist,pan=l.split('gcLaneMix| ',1)[1].split()
    sounds.append((float(t),name,float(vol),float(pitch),float(dist),float(pan)))
print(summary['s'],len(frames),'frames')
assert len(frames)>1250 and summary['time']-frames[-1][0]<.16
# Trim any initial camera warm-up before the order is submitted.
while len(frames)>1 and frames[0][0]<4.15 and frames[1][0]-frames[0][0]>.09:
    frames.pop(0)
gaps=[b[0]-a[0] for a,b in zip(frames,frames[1:])]
print('Largest gap %.4f, 99th percentile %.4f, first and last %.3f %.3f' %
    (max(gaps),np.quantile(gaps,.99),frames[0][0],frames[-1][0]))
sfx=root/'client/art/gridcrew/sfx'
def load(path):
    pcm=subprocess.check_output(['ffmpeg','-v','error','-i',str(path),'-ar','44100','-ac','1','-f','f32le','-'])
    return np.frombuffer(pcm,'<f4').astype(float)
samples={f.stem:load(f) for f in sfx.glob('*.ogg')}
rate=44100
total=0
concat=['ffconcat version 1.0']
origin=frames[0][0]
duration=frames[-1][0]-origin+1/30
print(len(frames),round(duration,3),'seconds')
for idx,(t,f) in enumerate(frames):
    dt=frames[idx+1][0]-t if idx+1<len(frames) else 1/30
    assert .0001<dt<.100, (idx,dt)
    concat.extend(["file '"+f.as_posix().replace("'","'\\''")+"'",'option framerate 1000',f'duration {dt:.6f}'])
a=np.zeros((round(duration*rate),2))
for t,name,gain,pitch,dist,pan in sounds:
    if not origin<=t<origin+duration or name not in samples:continue
    pos=round((t-origin)*rate)
    wave_in=samples[name]
    buf=np.interp(np.arange(0,len(wave_in),pitch),np.arange(len(wave_in)),wave_in)
    end=min(len(a),pos+len(buf))
    if end<=pos:continue
    pan=np.clip(pan,-.97,.97)
    level=gain/(1+.17*dist)
    a[pos:end]+=buf[:end-pos,None]*np.sqrt([.5-.5*pan,.5+.5*pan])*level
    total+=1
n=min(rate//25,len(a)//2)
a[:n]*=np.linspace(0,1,n)[:,None]
a[-n:]*=np.linspace(1,0,n)[:,None]
assert total>12
print(total,'spatial sample events')
a=np.tanh(a*(1.15/max(.0001,np.max(np.abs(a)))))
with wave.open(str(lab/'mix.wav'),'wb') as w:
    w.setparams((2,2,rate,0,'NONE','not compressed'))
    w.writeframes((a*31600).astype('<i2').tobytes())
timeline=lab/'movie.ffconcat'
timeline.write_text('\n'.join(concat)+'\n',encoding='utf8')
subprocess.run(['ffmpeg','-v','error','-y','-safe','0','-i',str(timeline),'-i',str(lab/'mix.wav'),
    '-vf','fps=30,format=yuv420p','-c:v','libx264','-preset','medium','-crf','17','-c:a','aac',
    '-b:a','160k','-movflags','+faststart',str(output)],check=True)
subprocess.run(['ffmpeg','-v','error','-xerror','-i',str(output),'-f','null','-'],check=True)
print('Verified',output)
