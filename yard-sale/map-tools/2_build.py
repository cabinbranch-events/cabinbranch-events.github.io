import pyarrow.parquet as pq, collections, json, re
from shapely import wkb
from shapely.geometry import Polygon, box, Point
from shapely.strtree import STRtree
W,S,E,N=-77.3065,39.2128,-77.2785,39.2275
view=box(W,S,E,N)
R=lambda n:pq.read_table(n+'.parquet').to_pylist()
q=lambda x,y:[round((x-W)*1e6/10),round((y-S)*1e6/10)]   # 1e-5 deg ~ 1 m
# finer: 1e-5 deg is ~0.9-1.1 m
def ring(c):
    out=[];p=None
    for x,y in c:
        a=q(x,y)
        if a!=p: out+= a if p is None else [a[0]-p[0],a[1]-p[1]]
        p=a
    return out
roads=[]
for r in R('segment'):
    if r['subtype']!='road':continue
    c=r['class'];g=wkb.loads(r['geometry']).intersection(view)
    if g.is_empty:continue
    for l in getattr(g,'geoms',[g]):
        if l.geom_type!='LineString':continue
        k={'motorway':0,'trunk':1,'primary':1,'secondary':1,'tertiary':1,'residential':2,'unclassified':2,'living_street':2,'service':3,'footway':4,'path':4,'cycleway':4,'steps':4,'pedestrian':4,'track':4}.get(c,9)
        l=l.simplify(4e-6)
        roads.append([k,(r['names'] or {}).get('primary') or '',ring(l.coords),l.length])
print(collections.Counter(r[0] for r in roads))
skip={'Clarksburg Road','West Old Baltimore Road','Gateway Center Drive','Frederick Road'}
ad=collections.defaultdict(dict)
for x in R('address'):
    g=wkb.loads(x['geometry']);s=x['street']
    if s in skip or not(-77.3065<g.x<-77.2794 and 39.2138<g.y<39.2268):continue
    if s in('Birch Hollow Drive','Gosnell Farm Drive','Gathering Street','Rolling Pasture Road','Parkland Trace Terrace'):continue
    m=re.match(r'\d+',x['number'] or '')
    if m:ad[s].setdefault(int(m[0]),q(g.x,g.y))
print(len(ad),sum(map(len,ad.values())))
b=[]
for r in R('building'):
    g=wkb.loads(r['geometry'])
    if not g.intersects(view):continue
    for p in getattr(g,'geoms',[g]): b.append(ring(p.simplify(3e-6).exterior.coords))
parks=[]
for r in R('land_use'):
    if r['class'] in('park','playground','pitch','school','recreation_ground','grass','village_green'):
        g=wkb.loads(r['geometry'])
        if g.geom_type=='Point' or not g.intersects(view):continue
        for p in getattr(g.intersection(view),'geoms',[g.intersection(view)]):
            if p.geom_type=='Polygon':parks.append([{'school':1,'pitch':2}.get(r['class'],0),(r['names'] or {}).get('primary') or '',ring(p.simplify(4e-6).exterior.coords)])
water=[]
for r in R('water'):
    g=wkb.loads(r['geometry'])
    if g.geom_type in('Polygon','MultiPolygon') and g.intersects(view):
        for p in getattr(g.intersection(view),'geoms',[g.intersection(view)]):
            if p.geom_type=='Polygon':water.append(ring(p.simplify(4e-6).exterior.coords))
d=dict(origin=[S,W],size=[S,W,N,E],roads=[r[:3] for r in roads],parks=parks,water=water,buildings=b,homes={s:[v for n,p in sorted(a.items()) for v in (n,*p)] for s,a in sorted(ad.items())})
js='// Map of Cabin Branch, drawn by us so the site needs no outside map service. Coordinates are in 1e-5 degrees from origin.\n// Streets, parks, buildings: (c) OpenStreetMap contributors (ODbL) and Overture Maps Foundation, release 2026-12-16. House numbers: National Address Database (public domain).\nwindow.CB_MAP='+json.dumps(d,separators=(',',':'))+';\n'
open('map-data.js','w').write(js);print(len(js),len(b),len(parks),len(water),list(ad))
