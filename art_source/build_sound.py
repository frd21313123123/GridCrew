"""Original mono foley for GridCrew. Run with Python 3, numpy, ffmpeg on PATH."""
from pathlib import Path
import subprocess
import numpy as np

OUT = Path(__file__).resolve().parents[1] / 'client/art/gridcrew/sfx'
OUT.mkdir(exist_ok=True, parents=True)
rng = np.random.default_rng(411)
sr = 44100
pi = np.pi

def seconds(d):
    return np.arange(round(sr*d),dtype=float)/sr

def noise(t,lo=80,hi=10000):
    f = np.fft.rfftfreq(len(t),1/sr)
    a = rng.standard_normal(len(f))+1j*rng.standard_normal(len(f))
    a *= (1-np.exp(-(f/lo)**2))*np.exp(-(f/hi)**4)
    out = np.fft.irfft(a,n=len(t))
    return out / np.std(out)

def tone(t,freq):
    return np.sin(2*pi*np.cumsum(np.broadcast_to(freq,t.shape))/sr)

def pulse(t,at,d):
    return np.where(t>=at,np.exp(-np.maximum(t-at,0)/d),0)

def write(name,s,x):
    x=np.tanh(x*1.65)
    x*=np.minimum(1,s/.0015)*np.minimum(1,(s[-1]-s)/.022)
    subprocess.run(['ffmpeg','-hide_banner','-loglevel','error','-y','-f','f32le',
                    '-ar',str(sr),'-ac','1','-i','pipe:0','-c:a','libvorbis','-q:a','5',
                    '-map_metadata','-1',str(OUT/(name+'.ogg'))],
                   input=(x*.84/np.max(np.abs(x))).astype('<f4').tobytes(),check=True)

for off in (False,True):
    t=seconds(.43)
    rotor=(1-np.exp(-t*51))*np.exp(-np.maximum(0,t-.247)*21)
    speed=rotor*(190 if off else 157)*(1+(.74 if off else -.32)*t)
    air=noise(t,2700,11700)
    x=(.18*tone(t,speed)+.12*tone(t,speed*5.7)+.09*tone(t,speed*9.2)
       +air*.185+noise(t,350,2400)*.05)*rotor
    for j in range(10):
        a=.018+j*(.014 if off else .016)+rng.uniform(-.002,.002)+(0 if off else .074)
        x+=pulse(t,a,.006)*(noise(t,700,7800)*.32+tone(t,530)*.47+tone(t,2631)*.22)
    x+=air*pulse(t,.26,.046)*.135
    write('loosen' if off else 'tighten',t,x)
t=seconds(.39)
write('mallet',t,pulse(t,0,.052)*(.55*tone(t,238)+.23*tone(t,616))+
      pulse(t,.003,.16)*(.11*tone(t,849)+.075*tone(t,1137))+
      noise(t,460,8600)*pulse(t,0,.016)*.35)
t=seconds(.19)
write('step',t,pulse(t,0,.037)*(.51*tone(t,96-96*t)+.23*noise(t,80,480))+
      pulse(t,.044,.036)*noise(t,950,7200)*.085)
t=seconds(.36)
write('wheel',t,pulse(t,0,.085)*(.64*tone(t,112-127*t)+.09*noise(t,60,780))+
      pulse(t,.018,.079)*(.145*tone(t,381)+.064*noise(t,810,6200)))
t=seconds(.54)
write('jack',t,pulse(t,.043,.15)*(.23*noise(t,550,6800)+.16*tone(t,452+1039*t))+
      (pulse(t,.011,.033)+pulse(t,.314,.048))*(.32*tone(t,245)+.18*noise(t,210,2700)))
t=seconds(.27)
write('click',t,(pulse(t,.003,.028)+pulse(t,.065,.037))*
      (.29*tone(t,446)+.27*tone(t,1876)+.28*noise(t,920,8700)))
t=seconds(.95)
mix=noise(t,69,550)*.19+noise(t,1600,9700)*.06+tone(t,148+1.6*tone(t,5))*.088
for x in rng.uniform(.023,.922,20):
    mix+=.112*pulse(t,x,.025)*tone(t,rng.uniform(300,770)+4290*np.maximum(0,t-x))
write('pump',t,mix*(1-np.exp(-t*42)))
