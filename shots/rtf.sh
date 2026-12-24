# 文本编辑存的 RTF，里面的中文、日文是什么样
printf '计划招募 48 人。\n締め切りは水曜日です。\nplain words\n' > /tmp/a.txt; textutil -convert rtf -inputencoding UTF-8 /tmp/a.txt -output /tmp/a.rtf; echo "--- textutil"; cat /tmp/a.rtf; echo; file --mime-type -b /tmp/a.rtf
