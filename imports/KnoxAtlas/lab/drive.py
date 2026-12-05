#!/usr/bin/env python3
"""Lab-only closed-loop driver: a car follows a polyline at a steady, modest speed on real key presses.

Never shipped (tools/check.py refuses shipped Lua that names the lab). The game gets W, A, D and S as
key-down and key-up events through the lab's X display (tools/lab.py x keydown / keyup); the REPL
and the lab mod's telemetry file only READ state. The lab mod (AtlasLab) writes the car's tick, clock,
position, forward vector, speed, steering and pause state to atlaslab/veh.txt once a game tick, because a REPL
call is answered only every fourth tick (over a second at the frame rate of a two-core lab), too slow to
steer by.

The line is the mod's own route still to go (KnoxAtlas/Route remainingLine, fetched again every few seconds,
so a reroute is followed) or a polyline given as flat x,y numbers. Pure pursuit: the target is a point a
lookahead ahead along the line from the nearest point; A or D is held while the heading error is over a
dead band (with the error's trend added so that the key is let go before the car has turned enough),
W while below the speed asked for, S when well over it. It stops, with the keys let go and the brake held,
at the end of the line, after --seconds or --meters, or when it has left the line by --lost tiles or stood
still for --stuck seconds with the throttle held, and says which in the last line it prints.

  python3 lab/drive.py --root DIR --route                          # follow the mod's route to its end
  python3 lab/drive.py --root DIR --poly 10790,10296,10850,10296   # follow a given polyline
  python3 lab/drive.py --root DIR --route --kmh 20 --seconds 120
  python3 lab/drive.py --root DIR --place 10823,10110,S,0.5 --poly 10823,10110,10823,10189   # set a car up first

As a module: Driver(lab).run(source, stop=..., each=callback(state)) with each tick's state a dict.
The car must be started (engine running) with the player in the driver's seat; the lab sets that up
through the REPL (setup, not driving).
"""
import argparse, math, pathlib, sys, time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "tools"))
from lab import Lab  # noqa: E402

KEYS = {"left": "a", "right": "d", "gas": "w", "brake": "s"}


def read_vehicle(lab):
    """The car's last telemetry line, or None (no car, torn or missing file)."""
    try:
        text = (lab.lua / "veh.txt").read_text(errors="replace")
    except OSError:
        return None
    if not text.rstrip().endswith("--end--") or text.startswith("none"):
        return None
    f = text.split("\n")[0].split("\t")
    try:
        tick, ms, x, y, fx, fy, kmh, steer, paused = (float(v) for v in f[:9])
    except ValueError:
        return None
    return dict(tick=int(tick), ms=ms, x=x, y=y, fx=fx, fy=fy, kmh=kmh, steer=steer, paused=bool(paused))


def parse_line(text):
    nums = [float(v) for v in text.replace("{", " ").replace("}", " ").replace(",", " ").replace("\t", " ").split()]
    return [(nums[i], nums[i + 1]) for i in range(0, len(nums) - 1, 2)]


def route_line(lab):
    """The route still to go as the mod keeps it (flat points), through the REPL: read only."""
    out = lab.run_lua('local l = require("KnoxAtlas/Route").remainingLine() if #l > 4000 then return "" end return table.concat(l, " ")', 20)
    return parse_line(out) if out and not out.startswith("ERROR") else []


MOVE = """
local x, y = %s, %s
local p = getPlayer()
local old = p:getVehicle()
if old then old:exit(p) old:permanentlyRemove() end
p:setX(x) p:setY(y) p:setLastX(x) p:setLastY(y) p:setZ(0)
return 1
"""
PLACE = """
local x, y, dir, script, fuel = %s, %s, IsoDirections.%s, "%s", %s
local p = getPlayer()
local sq = getCell():getGridSquare(math.floor(x), math.floor(y), 0)
if not sq then return "square not loaded" end
local v = addVehicleDebug(script, dir, nil, sq)
if not v then return "no vehicle" end
v:enter(0, p)
v:tryStartEngine(true)
local tank = v:getPartById("GasTank")
if tank and fuel then tank:setContainerContentAmount(tank:getContainerCapacity() * fuel) end
AtlasLab.telemetry = true
return tostring(p:getVehicle() ~= nil)
"""


START = """
local p = getPlayer()
local v = p:getVehicle()
if not v then return "not in a car" end
if not v:isEngineRunning() then v:tryStartEngine(true) end
return tostring(v:isEngineRunning())
"""


def place(lab, x, y, direction="S", script="Base.CarNormal", fuel=None):
    """Setup, not driving: take the player out of any car (which is removed), move the player to x, y, wait for
    the square to load, put a started car of `script` on it facing `direction` (N, E, S, W...) with the player
    at the wheel and, if `fuel` is given, the tank at that share (0 to 1). The REPL does this; the keys do the
    driving. Returns what the game said ("true" when the player is in the car)."""
    lab.run_lua(MOVE % (x, y), 30)
    answer = "square not loaded"
    for _ in range(120):
        answer = lab.run_lua(PLACE % (x, y, direction, script, "nil" if fuel is None else fuel), 30)
        if answer != "square not loaded":
            break
        time.sleep(1)
    for _ in range(30):  # the engine takes a few seconds to start, and now and then another go
        time.sleep(1)
        if lab.run_lua(START, 30) == "true":
            break
    return answer


class Line:
    """A polyline with the nearest point found from the part of it the car has reached."""

    def __init__(self, pts):
        self.pts = [p for i, p in enumerate(pts) if i == 0 or p != pts[i - 1]]
        self.cum = [0.0]
        for a, b in zip(self.pts, self.pts[1:]):
            self.cum.append(self.cum[-1] + math.dist(a, b))
        self.at = 0  # index of the segment the car is on

    def length(self):
        return self.cum[-1]

    def nearest(self, x, y, reach=60):
        """(distance along, distance off) of the nearest point of the segments from the one the car is on, a window ahead."""
        best = (1e18, 0.0, self.at)
        for i in range(self.at, min(len(self.pts) - 1, self.at + reach)):
            (x1, y1), (x2, y2) = self.pts[i], self.pts[i + 1]
            dx, dy = x2 - x1, y2 - y1
            n = dx * dx + dy * dy
            t = 0 if n == 0 else max(0, min(1, ((x - x1) * dx + (y - y1) * dy) / n))
            d = math.hypot(x - (x1 + t * dx), y - (y1 + t * dy))
            if d < best[0] - 1e-9:
                best = (d, self.cum[i] + t * math.sqrt(n), i)
        self.at = best[2]
        return best[1], best[0]

    def point(self, s):
        s = min(s, self.cum[-1])
        i = max(self.at, 0)
        while i < len(self.pts) - 2 and self.cum[i + 1] < s:
            i += 1
        span = self.cum[i + 1] - self.cum[i]
        t = 0 if span == 0 else (s - self.cum[i]) / span
        (x1, y1), (x2, y2) = self.pts[i], self.pts[i + 1]
        return x1 + t * (x2 - x1), y1 + t * (y2 - y1)


class Driver:
    def __init__(self, lab, kmh=18.0, lost=30.0, stuck=12.0, dead=0.07, lead=0.6, lookahead=(7.0, 0.9), refetch=6.0, quiet=False):
        self.lab, self.kmh, self.lost, self.stuck, self.dead, self.lead = lab, kmh, lost, stuck, dead, lead
        self.look = lookahead  # tiles: base + per tile a second of speed
        self.refetch, self.quiet = refetch, quiet
        self.held = set()
        self.trace = []

    def keys(self, want):
        """Make the keys held exactly `want`, by key-down and key-up."""
        for k in self.held - want:
            self.lab.pointer(["keyup", KEYS[k]])
        for k in want - self.held:
            self.lab.pointer(["keydown", KEYS[k]])
        self.held = set(want)

    def release(self, brake=False):
        self.keys({"brake"} if brake else set())

    def run(self, source, seconds=None, meters=None, each=None, end_radius=9.0):
        """source: 'route', a list of (x, y) or a function giving one. Returns why it stopped and a summary."""
        lab = self.lab
        lab.run_lua("AtlasLab.telemetry = true return 1", 20)
        line = None
        fetched = 0.0
        prev = None
        started = time.time()
        start_xy = None
        gas_since = None
        why = "done"
        try:
            while True:
                s = read_vehicle(lab)
                now = time.time()
                if seconds and now - started > seconds:
                    why = "time"
                    break
                if s is None or (prev and s["tick"] == prev["tick"]):
                    if now - started > 20 and s is None and not prev:
                        why = "no car"
                        break
                    time.sleep(0.02)
                    continue
                if s["paused"]:
                    prev = s
                    time.sleep(0.05)
                    continue
                if start_xy is None:
                    start_xy = (s["x"], s["y"])
                if line is None or now - fetched > self.refetch:
                    pts = route_line(lab) if source == "route" else (source() if callable(source) else source)
                    fetched = time.time()
                    if len(pts) >= 2:
                        line = Line(pts)
                    elif line is None:
                        why = "no line"
                        break
                speed = s["kmh"] / 3.6
                along, off = line.nearest(s["x"], s["y"])
                remaining = line.length() - along
                look = self.look[0] + self.look[1] * max(speed, 0)
                tx, ty = line.point(along + look)
                if remaining < look:
                    tx, ty = line.pts[-1]
                heading = math.atan2(s["fy"], s["fx"])
                want = math.atan2(ty - s["y"], tx - s["x"])
                err = (want - heading + math.pi) % (2 * math.pi) - math.pi  # > 0: the target is to the right (y grows south)
                trend = 0.0
                if prev and s["ms"] > prev["ms"]:
                    trend = ((err - prev["err"] + math.pi) % (2 * math.pi) - math.pi) / ((s["ms"] - prev["ms"]) / 1000.0)
                s["err"] = err
                lead_err = err + self.lead * trend
                key = set()
                if lead_err > self.dead:
                    key.add("right")
                elif lead_err < -self.dead:
                    key.add("left")
                if abs(err) > 1.2:  # facing away: slow down while turning
                    target = 6.0
                else:
                    target = self.kmh * (0.55 if abs(err) > 0.5 else 1.0)
                if remaining < 25:
                    target = min(target, max(4.0, remaining * 0.6))
                if s["kmh"] < target:
                    key.add("gas")
                elif s["kmh"] > target + 5:
                    key.add("brake")
                done = remaining < end_radius
                if done:
                    key = {"brake"} if s["kmh"] > 3 else set()
                self.keys(key)
                row = dict(s, along=along, off=off, remaining=remaining, keys="".join(sorted(k[0] for k in key)), target=target)
                self.trace.append(row)
                prev = s
                if each:
                    each(row)
                    # A callback that took a while (a pause, a menu) is not time stood still, and the keys are pressed
                    # again from the start: the game did not take a key held down across a click on its pause button.
                    if time.time() - now > 2:
                        gas_since = None
                        self.keys(set())
                        prev = None
                if done and abs(s["kmh"]) < 3:
                    why = "arrived"
                    break
                if off > self.lost:
                    why = f"lost the line ({off:.0f} tiles off)"
                    break
                if "gas" in key and abs(s["kmh"]) < 1.0:
                    gas_since = gas_since or now
                    if now - gas_since > self.stuck:
                        why = "stuck"
                        break
                else:
                    gas_since = None
                if seconds and now - started > seconds:
                    why = "time"
                    break
                if meters and math.dist(start_xy, (s["x"], s["y"])) > meters:
                    why = "distance"
                    break
        finally:
            self.release(brake=True)
            time.sleep(1.5)
            self.release()
        last = self.trace[-1] if self.trace else {}
        return why, dict(seconds=round(time.time() - started, 1), ticks=len(self.trace), x=last.get("x"), y=last.get("y"),
                         max_off=round(max((r["off"] for r in self.trace), default=0), 1), max_kmh=round(max((r["kmh"] for r in self.trace), default=0), 1))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", required=True)
    ap.add_argument("--route", action="store_true", help="follow the mod's route still to go")
    ap.add_argument("--poly", help="x1,y1,x2,y2,... or a file holding them")
    ap.add_argument("--kmh", type=float, default=18.0)
    ap.add_argument("--seconds", type=float)
    ap.add_argument("--meters", type=float)
    ap.add_argument("--lost", type=float, default=30.0)
    ap.add_argument("--stuck", type=float, default=12.0)
    ap.add_argument("--dead", type=float, default=0.07)
    ap.add_argument("--lead", type=float, default=0.6)
    ap.add_argument("--place", help="first set up (REPL): X,Y,DIRECTION[,fuel share], a started car there with the player in it")
    ap.add_argument("--print-every", type=float, default=5.0, help="seconds between progress lines")
    args = ap.parse_args()
    lab = Lab(args.root)
    if args.route == bool(args.poly):
        sys.exit("give --route or --poly")
    source = "route" if args.route else parse_line(pathlib.Path(args.poly).read_text() if pathlib.Path(args.poly).exists() else args.poly)
    if args.place:
        f = args.place.split(",")
        print("place:", place(lab, float(f[0]), float(f[1]), f[2], fuel=float(f[3]) if len(f) > 3 else None))
        time.sleep(4)
    drv = Driver(lab, kmh=args.kmh, lost=args.lost, stuck=args.stuck, dead=args.dead, lead=args.lead)
    last = [0.0]

    def each(r):
        if time.time() - last[0] >= args.print_every:
            last[0] = time.time()
            print(f"t={r['tick']} x={r['x']:.1f} y={r['y']:.1f} {r['kmh']:.1f}km/h off={r['off']:.1f} left={r['remaining']:.0f} err={r['err']:+.2f} keys={r['keys']}", flush=True)
    why, summary = drv.run(source, seconds=args.seconds, meters=args.meters, each=each)
    print("stopped:", why, summary)


if __name__ == "__main__":
    main()
