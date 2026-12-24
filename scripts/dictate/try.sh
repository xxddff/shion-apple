#!/bin/bash
# 给用户在自己的 Mac 上跑一遍：先对着麦克风说一分钟，几种识别各写各的；再让它自己认五分钟，看系统的识别会不会崩。
# 用法：解开 out.tgz，在那个文件夹里 bash try.sh。结果都在 result.txt。
cd "$(dirname "$0")" || exit
{ sw_vers; sysctl -n machdep.cpu.brand_string hw.memsize; } > result.txt
three=zh_CN,ja_JP,en_US
Hear.app/Contents/MacOS/Hear --compare $three --seconds 60 | tee -a result.txt
echo "说完了。下面它自己认五分钟，不用管，也不出声。"
for locale in zh_CN ja_JP en_US; do LIMIT=1200 ./probe assets dictation $locale; done >> result.txt
ENDING=end bash storm.sh . storm 300 >> result.txt 2>&1
echo "好了，把这个文件发回来：$PWD/result.txt"
