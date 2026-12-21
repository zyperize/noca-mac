"""Read-only local planner benchmark. No proposal is executed."""
from pathlib import Path
import sys, time, json, statistics, re, ctypes
here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parents[1]))
import assistant, planner, baseline, v2, v3
import mlx.core as mx

def measure():
    buf = (ctypes.c_uint64 * 40)()
    import os
    result = ctypes.CDLL('/usr/lib/libproc.dylib').proc_pid_rusage(os.getpid(), 2, ctypes.byref(buf))
    return round(buf[9]/1048576) if result == 0 else None


def run(model, version, suite):
    assistant.MODEL = 'mlx-community/' + model + '-4bit'
    fn = {"baseline":baseline.plan,"v2":v2.plan,"v3":v3.plan}.get(version,planner.plan)
    rows = (here / (suite+'.tsv')).read_text().splitlines()
    start = time.monotonic()
    assistant.brain()
    fn('What time is it?')
    print(model, version, suite, 'startup incl warmup',round(time.monotonic()-start,2),flush=True)
    calls=[]
    generate=assistant.generate
    def timed(*args,**kwargs):
        now=time.monotonic()
        result=generate(*args,**kwargs)
        calls.append(time.monotonic()-now)
        return result
    assistant.generate=timed
    stats=[]
    path=here / f'{model}-{version}-{suite}.jsonl'
    with path.open('w') as f:
        for i,line in enumerate(rows):
            tool,terms,follow,q=line.split('\t')
            start=time.monotonic()
            calls.clear()
            raw=fn(q)
            sec=round(time.monotonic()-start,3)
            try:
                obj=json.loads(raw)
                t,a,z=[obj[k].lower().strip() for k in ('tool','arg','then')]
            except (TypeError, KeyError, ValueError, AttributeError):
                t,a,z='invalid','',''
            route=t==tool
            arg=terms=='-' or all(x in a for x in terms.split(','))
            passed=route and arg and z==('' if follow=='-' else follow)
            item=dict(id=i+1,inferences=len(calls),route=route,passed=passed,seconds=sec,footprint=measure(),raw=raw)
            stats.append(item)
            f.write(json.dumps(item)+'\n');f.flush()
            if not passed: print(i+1,raw[:140],flush=True)
    ms=sorted(x['seconds'] for x in stats)
    print('n',len(stats),'route',sum(x['route'] for x in stats),'full',sum(x['passed'] for x in stats),'median',statistics.median(ms),'p95',ms[int(.95*len(ms))],'peak MiB',max(x['footprint'] or 0 for x in stats),'MLX',round(mx.get_peak_memory()/1048576),flush=True)

if __name__=='__main__': run(*sys.argv[1:])
