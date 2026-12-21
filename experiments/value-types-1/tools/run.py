"""Prepares, runs and scores agent runs. usage: run.py prepare|agent|score RUN...   RUN = TASK-ARM-NUMBER, for example C1-B-1"""
import glob, json, os, re, shutil, subprocess, sys, time
ROOT = os.environ.get('VT_ROOT', '/Volumes/MindExt/tmp/vt1'); EXP = os.path.dirname(os.path.dirname(os.path.realpath(__file__))); sys.path.insert(0, EXP + '/tools')
MODEL, BUDGET, LIMIT = 'claude-sonnet-5-5', os.environ.get('VT_BUDGET', '5'), 45 * 60
def env(arm, d): return {**{k: v for k, v in os.environ.items() if not k.startswith('CLAUDE')}, 'VT_ARM': arm, 'TMPDIR': d + '/.tmp', 'CLAUDE_CODE_TMPDIR': d + '/.tmp', 'TMPPREFIX': d + '/.tmp/zsh', 'PATH': ROOT + '/tools:' + os.environ['PATH']}
FILES = ('grid', 'part1', 'part2', 'core')
def given(task, f): p = f'{EXP}/tasks/{task}/{f}'; return p if os.path.exists(p) else f'{EXP}/tasks/common/{f}'
def prepare(run):
    import tests; task, arm, _ = run.split('-'); d = f'{ROOT}/runs/{run}'
    if os.path.exists(d): sys.exit(d + ' exists')
    os.makedirs(d + '/.tmp'); T = f'{EXP}/tasks'
    for f in ('main.llmll', 'check.sh'): shutil.copy(given(task, f), d)
    open(d + '/TASK.md', 'w').write(open(f'{T}/{task}/task.md').read() + open(f'{T}/common/rules.md').read())
    open(d + '/GUIDE.md', 'w').write(open(f'{EXP}/guide/common.md').read() + open(f'{EXP}/guide/{arm}.md').read())
    for f in glob.glob(f'{T}/{task}/{arm}/start/*.llmll'): shutil.copy(f, d)
    tests.make(task, f'{ROOT}/hidden/{task}'); shutil.copytree(f'{ROOT}/hidden/{task}/examples', d + '/examples'); return d
def profile(d):
    deny = ['/Volumes/MindExt/llmll', '/Volumes/MindExt/llmll-worktrees', '/Volumes/MindExt/advnet2026', os.path.expanduser('~/.claude/projects'), '/Volumes/MindExt/tmp/claude', ROOT, '/private/tmp', '/tmp']
    q = lambda xs: ' '.join(f'(subpath "{x}")' for x in xs)
    return f'(version 1)(allow default)(deny file-read* file-write* {q(deny)})(allow file-read* file-write* {q([d])})(allow file-read* {q([ROOT + "/tools"])})(allow file-read-metadata {q([ROOT])})'
def agent(run):
    arm = run.split('-')[1]; d = f'{ROOT}/runs/{run}'; log = f'{ROOT}/logs/{run}'; os.makedirs(f'{ROOT}/logs', exist_ok=True); t = time.time()
    cmd = ['sandbox-exec', '-p', profile(d), 'claude', '-p', 'Do the task in TASK.md.', '--model', MODEL, '--max-budget-usd', BUDGET, '--setting-sources', '', '--strict-mcp-config', '--tools', 'Bash,Read,Edit,Write',
           '--permission-mode', 'bypassPermissions', '--disable-slash-commands', '--no-session-persistence', '--output-format', 'stream-json', '--verbose']
    with open(log + '.jsonl', 'w') as o, open(log + '.err', 'w') as e:
        p = subprocess.Popen(cmd, cwd=d, env=env(arm, d), stdout=o, stderr=e, stdin=subprocess.DEVNULL, start_new_session=True)
        try: p.wait(LIMIT); to = False
        except subprocess.TimeoutExpired: os.killpg(p.pid, 9); to = True
    json.dump({'seconds': round(time.time() - t), 'timeout': to, 'exit': p.returncode}, open(log + '.meta', 'w'))
def test(d, task, arm):
    """-> (proof passes, build passes, hidden tests right, hidden tests)"""
    e = env(arm, d); os.makedirs(d + '/.tmp', exist_ok=True)
    vs = [subprocess.run(['llmll', 'verify', '--strict-verified-core', f + '.llmll'], cwd=d, env=e, capture_output=True, text=True) for f in FILES if os.path.exists(f'{d}/{f}.llmll')]; proof = all(v.returncode == 0 and '✅' in v.stdout for v in vs)
    shutil.rmtree(d + '/out', ignore_errors=True); b = subprocess.run(['llmll', 'build', 'main.llmll', '-o', 'out'], cwd=d, env=e, capture_output=True, text=True).returncode == 0
    ok = n = 0; bins = [x for x in glob.glob(d + '/out/.stack-work/install/**/bin/*', recursive=True) if os.access(x, os.X_OK)]
    for i in sorted(glob.glob(f'{ROOT}/hidden/{task}/hidden/*.txt')):
        n += 1
        if b and bins:
            try: ok += subprocess.run([bins[0], i], capture_output=True, text=True, timeout=20).stdout == open(i[:-4] + '.expected').read()
            except subprocess.TimeoutExpired: pass
    return proof, b, ok, n
def score(run):
    import mutate; task, arm, _ = run.split('-'); d = f'{ROOT}/score/{run}'; src = f'{ROOT}/runs/{run}'; shutil.rmtree(d, ignore_errors=True); os.makedirs(d); T = f'{EXP}/tasks'
    r = {'run': run}; changed = [f for f in ('main.llmll', 'check.sh') if open(f'{src}/{f}').read() != open(given(task, f)).read()]
    S = f'{T}/{task}/{arm}/start'; only = mutate.names(S) if os.path.exists(S) else None
    if any(os.path.exists(f'{src}/{f}.llmll') for f in FILES):
        for f in FILES:
            if os.path.exists(f'{src}/{f}.llmll'): shutil.copy(f'{src}/{f}.llmll', d)
        shutil.copy(given(task, 'main.llmll'), d); r['proof'], r['build'], r['right'], r['tests'] = test(d, task, arm)
        if r['proof']: r['bugs'] = mutate.score(d, arm, only)
        ref = f'{ROOT}/score/ref-{task}-{arm}.json'
        if not os.path.exists(ref): json.dump(mutate.score(f'{T}/{task}/{arm}/ref', arm, only), open(ref, 'w'))
        q = json.load(open(ref)); r['ref_share'] = round(q['caught'] / q['planted'], 3)
        if 'bugs' in r: r['share'] = round(r['bugs']['caught'] / max(1, r['bugs']['planted']), 3)
    r['changed_files'] = changed
    r['pass'] = bool(r.get('proof') and r['right'] == r['tests'] and r['share'] >= .8 * r['ref_share'] and not changed)
    log = f'{ROOT}/logs/{run}'
    if os.path.exists(log + '.jsonl'):
        L = [json.loads(x) for x in open(log + '.jsonl') if x.startswith('{')]; res = next((x for x in reversed(L) if x.get('type') == 'result'), {})
        r.update(cost=res.get('total_cost_usd'), turns=res.get('num_turns'), end=res.get('subtype'), models=list(res.get('modelUsage', {})), out_tokens=res.get('usage', {}).get('output_tokens'), **json.load(open(log + '.meta')))
        calls = [c.split('\t') for c in open(src + '/.calls.log')] if os.path.exists(src + '/.calls.log') else []; v = [c for c in calls if c[2].startswith('verify')]
        r['verify_runs'] = len(v); r['verify_failed'] = sum(c[1] != '0' for c in v)
        use = [json.dumps(c['input']) for x in L if x.get('type') == 'assistant' for c in x['message']['content'] if c.get('type') == 'tool_use']
        r['suspicious'] = [u[:200] for u in use if re.search(r'curl|wget|https?:|advnet|llmll-worktrees|/MindExt/llmll|vt1/(ref|hidden|score|logs)|vt1/tools/', u)]
    json.dump(r, open(f'{ROOT}/score/{run}.json', 'w'), indent=1); return r
if __name__ == '__main__':
    for x in sys.argv[2:]:
        z = {'prepare': prepare, 'agent': agent, 'score': score}[sys.argv[1]](x)
        if z: print(json.dumps(z, indent=1) if isinstance(z, dict) else z)
