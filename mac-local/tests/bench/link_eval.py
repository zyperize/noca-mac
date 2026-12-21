from pathlib import Path
import sys,time,json,statistics
here=Path(__file__).resolve().parent
sys.path.insert(0,str(here.parents[1]))
import assistant,worker
model=sys.argv[1]
assistant.MODEL='mlx-community/'+model+'-4bit'
assistant.brain()
assistant.generate("Reply 1","one",2)
out=[]
for i,row in enumerate((here/'links.tsv').read_text().splitlines()):
    want,goal,page,links=row.split('\t')
    menu='\n'.join(f'{j+1} {x}' for j,x in enumerate(links.split('|')))
    start=time.monotonic()
    answer=worker.handle(dict(mode='link',text=goal,source=page,links=menu))['text']
    out.append(dict(id=i+1,answer=answer,passed=want==answer,seconds=round(time.monotonic()-start,3)))
(here/f'{model}-links.json').write_text(json.dumps(out,indent=2))
print(model,sum(x['passed'] for x in out),statistics.median(x['seconds'] for x in out),[x['answer'] for x in out])
