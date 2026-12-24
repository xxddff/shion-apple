#!/bin/bash
# 框一块：从小 App 里启动 screencapture -i，问的是谁、怎么问、按 Esc 是什么样；再试系统的“截屏”App。
set -uo pipefail; source "$(dirname "$0")/tools.sh"; stage
printf '屏幕上的字。\n田中さんへの返信、来週の火曜でお願いします。\n' > "$W/target.txt"; open -a TextEdit "$W/target.txt"; sleep 3
approvals() { defaults read "$HOME/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist" 2>&1; }
run() { local app=$1 n=$2; shift 2; open -n "$app" --args region --out "$OUT/$n" "$@"; wait_for "$OUT/$n.txt" 启动了 15; sleep 3; }
who() { echo "—— $1"; cat "$OUT/$1.txt"; grep "org.example.capture" "$OUT/$1.system.log" | grep -E 'Handling access request|AUTHREQ_(PROMPT|RESULT)|bypass|privacy|Hint' | cut -c1-460 | head -20; }
prompt=universalAccessAuthWarn
allow() { sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded) VALUES('kTCCServiceScreenCapture','org.example.capture.$1',0,2,4,1,NULL,NULL,0,'UNUSED',NULL,0,1700000000,NULL,NULL,'UNUSED',1700000000);"; }

say "一、没给过权限：启动之后先看有没有弹窗，再拖一块"
app=$(make_app region-ask); mark; run "$app" ask1; shot ask1-1-started; words $prompt
hand drag 300 260 700 460; sleep 3; shot ask1-2-dragged; words $prompt | tee "$OUT/ask1-words.txt"; cutlog ask1.system; who ask1
say "点“拒绝”，再来一次"
press $prompt "Deny"; sleep 2; shot ask1-3-denied; pkill -f region-ask; sleep 1
mark; run "$app" ask2; hand drag 300 260 700 460; sleep 3; shot ask2-2-dragged; words $prompt | tee "$OUT/ask2-words.txt"; cutlog ask2.system; who ask2
press $prompt "Deny"; pkill -f region-ask; sleep 1

say "二、直接在权限库里写上“允许”，再启动：看还有没有第二道提醒"
app=$(make_app region-allowed)
allow region-allowed
mark; run "$app" allowed1; hand drag 300 260 700 460; sleep 4; shot allowed1-2-dragged; for p in $prompt UserNotificationCenter replayd CoreServicesUIAgent; do echo "[$p]"; words $p | head -12; done | tee "$OUT/allowed1-words.txt"
cutlog allowed1.system; who allowed1; approvals | tee "$OUT/approvals-1.txt"
say "三、同一个 App 再来一次，按 Esc"
pkill -f region-allowed; sleep 1
mark; run "$app" allowed2; hand key 53; sleep 2; shot allowed2-2-esc; cutlog allowed2.system; who allowed2
say "四、再来一次，按空格换成选窗口，点一下"
mark; run "$app" allowed3; hand key 49; sleep 1; hand move 300 200; sleep 1; shot allowed3-1-window; hand click 300 200; sleep 3; shot allowed3-2-clicked; cutlog allowed3.system; who allowed3; approvals | tee "$OUT/approvals-2.txt"
sips -g pixelWidth -g pixelHeight "$OUT/allowed1.png" "$OUT/allowed3.png" 2>&1

sleep 6; shot allowed4-later; words UserNotificationCenter | tee "$OUT/allowed4-words.txt"
say "五、主动请求权限；给了之后，同一个进程里看得到吗"
app=$(make_app region-access); open -n "$app" --args access --out "$OUT/access"; sleep 4; shot access-1; words $prompt | head -12; allow region-access; sleep 5; cat "$OUT/access.txt"; pkill -f region-access
exit 0
