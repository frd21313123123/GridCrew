"""GridCrew radial slick. Measurements are in metres, axle along X."""
from math import cos, sin, tau, pi
from random import Random


def point(x, a, r):
    return x, r*sin(a), -r*cos(a)


def crown(b):
    # A shallow crown and twelve *recessed* tread-depth witness wells. Radial
    # edge loops continue through the well's chamfer and rubber floor.
    n=96
    def r(x): return .340-.00085*(x/.105)**2
    xs=[-.105,-.088,-.050,-.020,.020,.050,.088,.105]
    verts=[point(x,tau*i/n,r(x)) for x in xs for i in range(n)]
    faces=[]
    for j in range(len(xs)-1):
        for i in range(n):
            a,c=j*n+i,j*n+(i+1)%n
            prev=[a,c,c+n,a+n]
            if j not in (1,3,5) or i%24 != (j-1)//2:
                faces.append(prev)
                continue
            x=(xs[j]+xs[j+1])*.5
            angle=(i+.5)*tau/n
            # First connect the corners to the four diagonal lip vertices.
            for radius,depth in ((.007,0),(.0048,.0006),(.004,.0038)):
                ring=[]
                for k in range(8):
                    alpha=-3*pi/4+k*tau/8
                    xx=x+radius*sin(alpha)
                    ring.append(len(verts))
                    verts.append(point(xx,angle+radius*cos(alpha)/.34,r(xx)-depth))
                if len(prev)==4:
                    for m in range(4):
                        p,q=prev[m],prev[(m+1)%4]
                        u,v,w=ring[2*m],ring[2*m+1],ring[(2*m+2)%8]
                        faces.extend([(p,q,v),(q,w,v),(p,v,u)])
                else:
                    for m in range(8):
                        k=(m+1)%8
                        faces.append((prev[m],prev[k],ring[k],ring[m]))
                prev=ring
            faces.append(prev)
    b.add(verts,faces,'tire')


def build(b,R):
    ax=R(0,90,0)
    # Continuous radius from bead through rolled sidewall to rounded shoulder.
    curve=[(.061,.227),(.116,.233),(.135,.242),(.14,.251),(.142,.266),(.143,.283),
           (.1415,.297),(.139,.311),(.135,.321),(.13,.328),(.124,.3335),
           (.117,.337),(.110,.3386),(.105,.33915)]
    for s in (-1,1):
        sequence=curve if s<0 else reversed(curve)
        b.loft('tire',[(s*x,r,r) for x,r in sequence],96,rot=ax,caps=False)
        # Bead protector, shallow mould ridges and fiducial paint dot.
        b.ring('sidewall',(s*.1407,0,0),.259,.0019,ax,72,5)
        b.ring('sidewall',(s*.141,0,0),.295,.00125,ax,72,5)
        b.ring('rubber',(s*.1378,0,0),.315,.0018,ax,72,5)
        b.rod('safety',(s*.14,.257*cos(.83),.257*sin(.83)),(s*.142,.257*cos(.83),.257*sin(.83)),.0045,10)
        # A low-profile mould barcode rather than flat white lettering.
        for j in range(21):
            theta=tau*.235+j*.011
            thick=.001 if j%5 in (1,2) else .0021
            r=.298
            loc=(s*.1421,r*cos(theta),r*sin(theta))
            b.box('rubber',loc,(.0015,.012,thick),R(theta*180/pi,0,0),.00025)
        # Shallow chevrons around the outer sidewall, fading into the tread.
        for j in range(60):
            a=tau*j/60
            poly=[point(s*x,a+s*u,r) for x,u,r in
                ((.1377,0,.316),(.1377,.012,.316),(.1325,.034,.327),(.1325,.023,.327))]
            b.add(poly,[(3,2,1,0)],'sidewall',False)
    crown(b)


def overlays(Shape,R):
    # Diagnostic bands are never drawn during normal driving. The owner
    # can opt in. Their centres are positioned separately using the hub axis.
    ax=R(0,90,0)
    b=Shape()
    b.loft('stripe',[(-.033,.339,.339),(-.032,.344,.344),(.032,.344,.344),(.033,.339,.339)],
           72,rot=ax,caps=False)
    band=b.finish('treadBand')
    # A thin double-sided annulus carries the same reading from a side
    # camera. It is not part of the normally rendered sidewall.
    b=Shape()
    b.loft('stripe',[(-.001,.294,.294),(-.001,.307,.307),(.001,.307,.307),
                     (.001,.294,.294),(-.001,.294,.294)],72,rot=ax,caps=False,smooth=False)
    side=b.finish('treadSide')
    # Deterministic rubber pickup, visible only at short range on worn
    # mounted slicks. No physics nodes, particles or collision primitives.
    b=Shape()
    rng=Random(70831)
    for j in range(48):
        a=rng.uniform(0,tau)
        x=rng.uniform(-.027,.027)
        length=rng.uniform(.004,.022)
        width=length*rng.uniform(.15,.55)
        b.orb('rubber' if j%4 else 'carbon',point(x,a,.33945),
              (width*.5,length*.5,rng.uniform(.0015,.0029)),5,3,R(a*180/pi,0,rng.uniform(-21,21)))
    wear=b.finish('treadWear')
    for item in (band,wear,side):
        item.hide_render=True
        item.hide_set(True)
