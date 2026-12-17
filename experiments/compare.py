"""Deterministic transport experiments. Count logical cycles, not Python time."""
from collections import deque
from dataclasses import dataclass
from random import Random
from statistics import median

N = 4
COUNT = 80


@dataclass(frozen=True)
class Job:
    src: int
    sequence: int
    dst: int
    arrival: int
    write: bool
    words: tuple[int, ...]
    wait: int


def workload(seed, mix):
    rng = Random(seed)
    streams = [deque() for _ in range(N)]
    for src, jobs in enumerate(streams):
        for seq in range(COUNT):
            size = 1 if mix == 'config' else rng.choice([1, 1, 2, 6, 8])
            dst = (src + rng.randrange(1, N)) % N
            wait = rng.randrange(5) if mix != 'slow' or dst else 40
            words = tuple(rng.getrandbits(32) for _ in range(size))
            jobs.append(Job(src, seq, dst, seq * (80 if mix == 'config' else 4),
                            bool(rng.getrandbits(1)), words, wait))
    return streams


def pack(words, lanes):
    beats = []
    for start in range(0, len(words), lanes):
        beats.append(sum(w << (i*32) for i, w in enumerate(words[start:start+lanes])))
    decoded = tuple((beats[i//lanes] >> (32*(i % lanes))) & 0xffffffff
                    for i in range(len(words)))
    assert decoded == words
    return len(beats)


@dataclass(frozen=True)
class Scheme:
    name: str
    lanes: int = 1
    grant: str = 'token'
    forward: str = 'pipeline'
    window: int = 1


def run(cfg, seed, mix):
    streams = workload(seed, mix)
    offered = {j for q in streams for j in q}
    done = set()
    now = cursor = 0
    latencies = []
    # All schemes serialize service. A source reserves its completion before issue.
    permits = cfg.window
    returns = deque()
    while len(done) < len(offered):
        while returns and returns[0] <= now:
            permits += 1
            returns.popleft()
        assert permits + len(returns) == cfg.window
        if not permits:
            now = returns[0]
            continue
        ready = [i for i, q in enumerate(streams) if q and q[0].arrival <= now]
        if cfg.grant == 'token':
            winner = cursor if cursor in ready else None
            cursor = (cursor+1) % N
        else:
            first = cursor if cfg.grant != 'fixed' else 0
            winner = min(ready, key=lambda s: (s-first) % N, default=None)
            if winner is not None:
                cursor = (winner+1) % N
                now += 2  # registered request and grant to a central scheduler
        if winner is None:
            now += 1
            continue
        j = streams[winner].popleft()
        permits -= 1
        beats = pack(j.words, cfg.lanes)
        out_hops = (j.dst - j.src) % N
        data_hops = out_hops if j.write else N-out_hops
        # Two headers, one traversal in all. A registered cut-through hop adds
        # one cycle; store-and-forward pays serialization at every data hop.
        serialization = beats * (data_hops if cfg.forward == 'store' else 1)
        # Release at the last return edge. The next token grant costs one
        # more cycle, counted by returns, not in the device service time.
        now += N + serialization + 2*len(j.words) + j.wait + 1
        assert j not in done and j.src == winner
        done.add(j)
        latencies.append(now-j.arrival+1)  # ready host samples result next edge
        # Distributed token becomes available at the next node one hop later.
        # A separate credit path models a four-cycle release flight.
        returns.append(now + (1 if cfg.grant == 'token' else N))
    assert done == offered and permits+len(returns) == cfg.window
    return 1000*len(done)/(now+1), sorted(latencies)[(len(done)*95-1)//100], max(latencies)


def pressure():
    # Each tick presents one job. A slow sink accepts every fourth tick.
    for mode in ('unprotected', 'ready', 'credit'):
        pending = deque(range(128))
        fifo, inflight, returns = deque(), deque(), deque()
        free, drops, completed = 4, 0, []
        for t in range(4096):
            if returns and t == returns[0]:
                returns.popleft()
                free += 1
            if fifo and t % 4 == 0:
                completed.append(fifo.popleft())
                if mode == 'credit':
                    returns.append(t+2)
            if inflight and t == inflight[0][0]:
                _, data = inflight.popleft()
                if len(fifo) < 4:
                    fifo.append(data)
                else:
                    drops += 1
            if pending:
                if mode == 'ready' and len(fifo) < 4:
                    fifo.append(pending.popleft())
                elif mode == 'unprotected' or (mode == 'credit' and free):
                    inflight.append((t+2, pending.popleft()))
                    if mode == 'credit':
                        free -= 1
            if mode == 'credit':
                assert free + len(fifo) + len(inflight) + len(returns) == 4
            if not (pending or fifo or inflight or returns):
                break
        assert len(completed)+drops == 128
        if mode != 'unprotected':
            assert completed == list(range(128))
        print('sink',mode,'delivered',len(completed),'dropped',drops,'drain',t)


def fairness():
    for policy in ('fixed', 'rr', 'token'):
        grants = [0]*N
        for turn in range(256):
            grants[0 if policy == 'fixed' else turn % N] += 1
        print('continuously eligible', policy, grants)


if __name__ == '__main__':
    schemes = [Scheme('token49'), Scheme('token81',2), Scheme('token145',4),
               Scheme('store49',forward='store'), Scheme('fixed49',grant='fixed'),
               Scheme('rr49-1',grant='rr'), Scheme('rr49-2',grant='rr',window=2)]
    print('mix scheme completions/1000cycles median[min,max] p95cycles median[min,max] maxcycles')
    for mix in ('config', 'mixed', 'slow'):
        results = {s: [] for s in schemes}
        for seed in range(5):
            for s in (schemes if seed % 2 == 0 else reversed(schemes)):
                results[s].append(run(s, seed, mix))
        for s, data in results.items():
            rate, p95, worst = zip(*data)
            print(mix, s.name, f'{median(rate):.2f}[{min(rate):.2f},{max(rate):.2f}]',
                  f'{median(p95)}[{min(p95)},{max(p95)}]',max(worst))
    pressure()
    fairness()
