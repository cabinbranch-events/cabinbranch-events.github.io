import sys,re,requests,fsspec,pickle
import pyarrow.parquet as pq, pyarrow.compute as pc, pyarrow as pa
from concurrent.futures import ThreadPoolExecutor
B='https://overturemaps-us-west-2.s3.us-west-2.amazonaws.com/'
W,S,E,N=-77.306,39.205,-77.254,39.246
def ls(p):
    out=[];tok=''
    while 1:
        r=requests.get(B,params={'list-type':2,'prefix':p,**({'continuation-token':tok} if tok else {})}).text
        out+=re.findall(r'<Key>([^<]+)</Key>',r)
        m=re.search(r'<NextContinuationToken>([^<]+)',r)
        if not m:return out
        tok=m[1]
fs=fsspec.filesystem('https')
def one(k):
    for t in range(3):
        try:
            f=fs.open(B+k,block_size=2**20*4,cache_type='readahead');pf=pq.ParquetFile(f)
            m=pf.metadata;ix={m.schema.column(i).path:i for i in range(len(m.schema))}
            a=[ix['bbox.'+c] for c in('xmin','xmax','ymin','ymax')];g=[]
            for r in range(m.num_row_groups):
                rg=m.row_group(r);s=[rg.column(i).statistics for i in a]
                if s[0].min<=E and s[1].max>=W and s[2].min<=N and s[3].max>=S:g.append(r)
            if not g:return None
            t=pf.read_row_groups(g);b=t['bbox'].combine_chunks()
            f_=lambda n:pc.struct_field(b,n)
            t=t.filter(pc.and_(pc.and_(pc.less(f_('xmin'),E),pc.greater(f_('xmax'),W)),pc.and_(pc.less(f_('ymin'),N),pc.greater(f_('ymax'),S))))
            return t if t.num_rows else None
        except Exception as e: err=e
    print('FAIL',k,err)
th,ty=sys.argv[1:]
ks=ls(f'release/2026-12-16.0/theme={th}/type={ty}/');print(ty,len(ks),'files')
with ThreadPoolExecutor(12) as x: r=[t for t in x.map(one,ks) if t]
t=pa.concat_tables(r,promote_options='default') if r else None
print(ty,t.num_rows if t else 0)
if t: pq.write_table(t,ty+'.parquet')
