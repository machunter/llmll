"""Runs the 40 runs of PLAN.md section 13 with a hard limit. usage: queue_strength.py CAP PARALLEL"""
import json, os, random, sys, threading, time
os.environ['VT_BUDGET'] = '1'; sys.path.insert(0, os.path.dirname(os.path.realpath(__file__))); import run
CAP, PAR = float(sys.argv[1]), int(sys.argv[2]); R = [f'{t}-{a}-s{i}' for t in ('H3', 'R1') for a in 'AB' for i in range(1, 11)]; random.Random(13).shuffle(R)
def cost(r):
    try: return next((x.get('total_cost_usd') or 1 for x in (json.loads(l) for l in reversed(open(f'{run.ROOT}/logs/{r}.jsonl').readlines()) if l.startswith('{')) if x.get('type') == 'result'), 1)
    except FileNotFoundError: return 1
lock = threading.Lock(); spent = 0.0; live = 0; done = {r for r in R if os.path.exists(f'{run.ROOT}/logs/{r}.meta')}; spent = sum(cost(r) for r in done); todo = [r for r in R if r not in done]
def work():
    global spent, live
    while True:
        with lock:
            if not todo: return
            if spent + live + 1 > CAP:
                if not live: print('LIMIT reached, not started:', todo, flush=True); return
                r = None
            else: r = todo.pop(0); live += 1
        if r is None: time.sleep(5); continue
        if not os.path.exists(f'{run.ROOT}/runs/{r}'):
            with lock: run.prepare(r)
        run.agent(r)
        with lock: live -= 1; c = cost(r); spent += c; print(f'{r} ${c:.3f} total ${spent:.2f}', json.load(open(f'{run.ROOT}/logs/{r}.meta')), flush=True)
ts = [threading.Thread(target=work) for _ in range(PAR)]; [t.start() for t in ts]; [t.join() for t in ts]; print('END', f'${spent:.2f}')
