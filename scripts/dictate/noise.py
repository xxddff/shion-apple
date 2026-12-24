# 取些不是说话的声音来试：咳嗽、敲键盘、关门、吸尘器……看会不会留成字。ESC-50，只在 CI 里现取现用，不放进仓库。
# 用法：python3 noise.py <放哪里>
import collections, concurrent.futures, csv, io, sys, urllib.request
from pathlib import Path
out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
base = "https://raw.githubusercontent.com/karolpiczak/ESC-50/master/"
get = lambda path: urllib.request.urlopen(base + path, timeout=60).read()
mouth = ["coughing", "sneezing", "breathing", "laughing", "snoring", "drinking_sipping"]       # 嘴边的多取几段
room = ["keyboard_typing", "mouse_click", "footsteps", "door_wood_knock", "door_wood_creaks", "clapping", "clock_tick", "vacuum_cleaner", "washing_machine", "rain", "wind",
        "siren", "car_horn", "engine", "crying_baby", "dog", "cat", "glass_breaking", "can_opening", "brushing_teeth", "water_drops", "pouring_water"]
want, jobs = {**{k: 6 for k in mouth}, **{k: 2 for k in room}}, []
seen = collections.Counter()
for row in csv.DictReader(io.StringIO(get("meta/esc50.csv").decode())):
    kind = row["category"]
    if seen[kind] < want.get(kind, 0): seen[kind] += 1; jobs.append((f"{kind}-{seen[kind]}", row["filename"]))
def save(job): (out / f"{job[0]}.raw.wav").write_bytes(get("audio/" + job[1]))
with concurrent.futures.ThreadPoolExecutor(8) as pool: list(pool.map(save, jobs))
print(len(jobs), "段")
