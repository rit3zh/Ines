import math, sys, colorsys
# Draws the Inès iris for AppIcon.icon: faceted petals in a disc-like rainbow foil.
# Usage: python3 Assets/icon-source/make-iris.py "Sources/Inès/Resources/AppIcon.icon/Assets/iris.svg"
# Then re-export the README image with ictool (see Icon Composer.app/Contents/Executables/ictool).
out = sys.argv[1]
C = 256
L = (-0.45, -0.89)                                  # light from the top, slightly left
fold = 'L257 132 C263 154 261 177 256 199 L256 249Z'
left  = 'M256 249 C218 218 204 179 222 137 C232 113 246 92 256 92 ' + fold
right = 'M256 249 C294 218 308 179 290 137 C280 113 266 92 256 92 ' + fold
rots = (0, 72, 144, 216, 288)

# CD-style diffraction: a pastel spectrum swept around the centre, twice.
def hue_at(deg):
    h = ((deg + 200) % 180) / 180.0                  # two full cycles per turn
    r, g, b = colorsys.hls_to_rgb(h, 0.79, 0.68)
    return '#%02X%02X%02X' % (round(r*255), round(g*255), round(b*255))
N, R = 180, 240
wedges = []
for i in range(N):
    a0, a1 = 360*i/N - 0.6, 360*(i+1)/N + 0.6          # overlap a hair so no seams show
    p = lambda a: (C + R*math.sin(math.radians(a)), C - R*math.cos(math.radians(a)))
    (x0, y0), (x1, y1) = p(a0), p(a1)
    wedges.append(f'    <path d="M{C} {C} L{x0:.2f} {y0:.2f} L{x1:.2f} {y1:.2f}Z" fill="{hue_at(360*(i+0.5)/N)}"/>')

def petals(fill):
    return '\n'.join(f'        <path d="{p}" transform="rotate({r} 256 256)"/>' for r in rots for p in (left, right))

# Folds: each half catches or loses the light, laid over the colour.
facets = []
for r in rots:
    a = math.radians(r)
    d = (math.sin(a), -math.cos(a))
    side = (d[1], -d[0])
    for path, s in ((left, side), (right, (-side[0], -side[1]))):
        b = 0.6 * (s[0]*L[0] + s[1]*L[1]) + 0.3 * (d[0]*L[0] + d[1]*L[1])
        fill, op = ('#FFFFFF', 0.10 + 0.42*b) if b > 0 else ('#2A1640', 0.06 - 0.36*b)
        facets.append(f'    <path d="{path}" fill="{fill}" fill-opacity="{op:.2f}" transform="rotate({r} 256 256)"/>')

svg = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="1024" height="1024">
  <defs>
    <mask id="bloom" maskUnits="userSpaceOnUse" x="0" y="0" width="512" height="512">
      <g fill="#fff">
{petals('#fff')}
      </g>
      <circle cx="256" cy="256" r="55" fill="#000"/>
    </mask>
    <radialGradient id="hub" cx="250" cy="248" r="26" gradientUnits="userSpaceOnUse">
      <stop offset="0" stop-color="#FFFFFF"/>
      <stop offset="1" stop-color="#C9CCD6"/>
    </radialGradient>
  </defs>
  <g mask="url(#bloom)">
{chr(10).join(wedges)}
{chr(10).join(facets)}
  </g>
  <circle cx="256" cy="256" r="22" fill="url(#hub)"/>
</svg>
'''
open(out, 'w').write(svg)
