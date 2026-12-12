from pathlib import Path
import sys,re
logs=Path("MPTest/notes")
evid=Path("tests/evidence")
for label,tag in zip(sys.argv[1::2],sys.argv[2::2]):
    for actor in ["A","B","host"]:
        data=(logs/(label+"-"+actor+".log")).read_text(encoding="utf-8-sig")
        out=[]
        for line in data.splitlines():
            if actor=='host':
                if not re.search(r'BeamMP Server v3|Lua v5|Loaded \d+ Mods|ALL SYSTEMS|GridCrew\] (Daytona|0\.5)|now synced!|Connection Terminated|Client connected',line):continue
                msg=line.replace("pilot is","Player is")
            else:
                if '|gcLive|' not in line and '.gcLive|' not in line:continue
                msg=line.split('gcLive| ',1)[-1].strip()
                if not re.match(r'^(GO|PEDALS|SCORE|TRACK|CLOCK|HANDSHAKE|STATE|STATUS world daytonaspeedway GC loaded|CMD \d+ (order|join|abort|grid|box|leave|syncCars|session|flag|quick|localcar|retry|disconnect))\b',msg): continue
                if 'STATUS' in msg and '0/0' in msg:continue
            assert not re.search(r'(?i)auth|token|key|guest|password|:\\|\b[A-Fa-f0-9]{28,}\b',msg)
            out.append(msg)
        assert out
        (evid/('mp-'+tag+'-'+actor+'.txt')).write_text('\n'.join(out)+'\n',encoding='utf-8')
        print(tag,actor,len(out))
