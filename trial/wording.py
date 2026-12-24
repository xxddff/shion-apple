"""界面要照系统的原话提醒用户，这里把几句话的中文和日文从系统和 Chrome 的资源里取出来。"""
import glob, json, plistlib, struct, subprocess
wanted = ['Share This Window', 'Share a Window', 'Allow JavaScript from Apple Events', 'Allow JavaScript from Apple events', 'Show features for web developers']
languages = ['en', 'zh_CN', 'zh-Hans', 'ja']

folders = ['/System/Library/CoreServices', '/System/Library/PrivateFrameworks', '/System/Library/Frameworks', '/System/Cryptexes/App/System/Applications/Safari.app', '/Applications/Safari.app']
found = subprocess.run(['grep', '-rlE', '--include=*.loctable', '|'.join(wanted), *folders], capture_output=True, text=True).stdout.split('\n')
for path in filter(None, found):
    with open(path, 'rb') as file: table = plistlib.load(file)
    for key, value in table.get('en', {}).items():
        if value in wanted: print(path, json.dumps({name: table.get(name, {}).get(key) for name in languages if name in table}, ensure_ascii=False))

def pack(path):
    """Chrome 的 locale.pak：开头是版本、编码、条数，后面一张“编号、位置”的表。"""
    with open(path, 'rb') as file: data = file.read()
    count = struct.unpack_from('<H', data, 8)[0]
    entries = [struct.unpack_from('<HI', data, 12 + 6 * i) for i in range(count + 1)]
    return {entries[i][0]: data[entries[i][1]:entries[i + 1][1]].decode('utf-8', 'replace') for i in range(count)}
root = (glob.glob('/Applications/Google Chrome.app/Contents/Frameworks/*/Versions/*/Resources') or [''])[0]
if root:
    packs = {name: pack(f'{root}/{name}.lproj/locale.pak') for name in ['en', 'zh_CN', 'ja']}
    for number, text in packs['en'].items():
        if text.replace('&', '') in wanted + ['Developer', 'View']: print('Chrome', number, json.dumps({name: packs[name].get(number) for name in packs}, ensure_ascii=False))
