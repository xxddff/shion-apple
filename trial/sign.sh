#!/bin/bash
# 照打包那一步走一遍：一张自签的代码签名证书 → p12 → 临时的钥匙串 → codesign。
# 证书当场造，私钥签完就删，不打印，也不放进结果里。
# 放好：$W/temp/<1..3> 下载来的原样（临时签名），$W/fixed/<1..3> 同样三版换成固定签名；$W/mic、$W/key 是两个小程序的几份。
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); ssl=/usr/bin/openssl
dir=$(mktemp -d "$W/secret.XXXXXX"); chain=$dir/sign.keychain-db; pass=$($ssl rand -hex 16)
trap 'security delete-keychain "$chain" 2> /dev/null || true; rm -rf "$dir"; echo "私钥和装它的钥匙串：$(ls "$W" | grep -c secret || true) 份还在"' EXIT

cert() {                                                                # cert <代号> <名字> [起 止]，时间写成 YYMMDDHHMMSSZ
  local at=$dir/$1 name=$2; mkdir -p "$at/new"; : > "$at/index"; echo 01 > "$at/serial"
  cat > "$at/cnf" <<CNF
[req]
prompt=no
distinguished_name=dn
x509_extensions=v3
[dn]
CN=$name
[v3]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
[ca]
default_ca=own
[own]
database=$at/index
serial=$at/serial
new_certs_dir=$at/new
default_md=sha256
policy=any
[any]
commonName=supplied
CNF
  if [ $# -lt 4 ]; then
    $ssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 -config "$at/cnf" -keyout "$at/key.pem" -out "$at/cert.pem" 2> /dev/null
  else
    $ssl req -new -newkey rsa:2048 -nodes -sha256 -config "$at/cnf" -keyout "$at/key.pem" -out "$at/ask.pem" 2> /dev/null
    $ssl ca -selfsign -batch -notext -config "$at/cnf" -extensions v3 -startdate "$3" -enddate "$4" -keyfile "$at/key.pem" -in "$at/ask.pem" -out "$at/cert.pem" 2> /dev/null
  fi
  $ssl pkcs12 -export -name "$name" -inkey "$at/key.pem" -in "$at/cert.pem" -passout "pass:$pass" -out "$at/id.p12"
  security import "$at/id.p12" -k "$chain" -P "$pass" -T /usr/bin/codesign > /dev/null
  $ssl x509 -in "$at/cert.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' > "$at/id"
  echo "证书 ${name}：$($ssl x509 -in "$at/cert.pem" -noout -startdate -enddate | tr '\n' ' ')指纹 $(cat "$at/id")"
}
hash() { codesign -d --verbose=4 "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
rule() { codesign -d -r- "$1" 2> /dev/null | sed -n 's/^#* *designated => //p'; }
# sign <证书的代号，- 是临时签名> <包> [别的参数]。按指纹认证书：按名字认的话，名字互相包含就分不清
sign() { local who=$1 what=$2; shift 2; [ "$who" = - ] || who=$(cat "$dir/$who/id"); codesign --force --deep --sign "$who" --keychain "$chain" ${1+"$@"} "$what" 2>&1; }

security create-keychain -p "$pass" "$chain"; security set-keychain-settings "$chain"; security unlock-keychain -p "$pass" "$chain"
security list-keychains -d user -s "$chain" $(security list-keychains -d user | tr -d '"')
read -r from to end <<< "$(python3 -c 'import datetime as d; n = d.datetime.now(d.timezone.utc); f = "%y%m%d%H%M%SZ"; e = n + d.timedelta(minutes=11); print((n - d.timedelta(minutes=2)).strftime(f), e.strftime(f), int(e.timestamp()))')"
cert main "Shion Trial Main"
cert short "Shion Trial Short" "$from" "$to" && echo "$end" > "$W/short-end" || echo "短命的那张没造成"
cert old "Shion Trial Old" 200101000000Z 210101000000Z || echo "过期的那张没造成"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$chain" > /dev/null 2>&1 || echo "私钥的使用范围没设成"
echo "--- 系统看这几张证书"; security find-identity -p codesigning "$chain" | sed 's/^ */  /'

echo "--- 真的 App，三次构建"
for n in 1 2 3; do
  temp=$W/temp/$n/ShionReborn.app fixed=$W/fixed/$n/ShionReborn.app; mkdir -p "$W/temp/$n" "$W/fixed/$n"
  ditto -x -k "$W/pkg/$n/ShionReborn-macOS.zip" "$W/temp/$n"; ditto "$temp" "$fixed"
  if ! said=$(sign main "$fixed"); then                       # 不先信任就签不了的话，记下来，信任以后再签
    echo "没信任就签不成：$said"; $ssl x509 -in "$dir/main/cert.pem" -out "$W/public.pem"
    sudo security authorizationdb write com.apple.trust-settings.admin allow > /dev/null 2>&1; sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$W/public.pem"
    sign main "$fixed"
  fi
  for one in "$temp" "$fixed"; do
    codesign --verify --deep --strict "$one" && ok=验过了 || ok=验不过
    echo "$(basename "$(dirname "$(dirname "$one")")") ${n}：$(plutil -extract CFBundleVersion raw -o - "$one/Contents/Info.plist") 号构建，${ok}，$(codesign -dvv "$one" 2>&1 | grep -E '^(Signature=|Authority=|TeamIdentifier=)' | tr '\n' ' ')"
    echo "    指纹 $(hash "$one")"; echo "    指定要求 $(rule "$one")"
  done
done
same() { [ "$1" = "$2" ] && echo 一样 || echo 不一样; }
for kind in temp fixed; do
  a=$W/$kind/1/ShionReborn.app b=$W/$kind/2/ShionReborn.app want=$(rule "$a")
  echo "${kind}：甲乙两版的指纹$(same "$(hash "$a")" "$(hash "$b")")，指定要求$(same "$want" "$(rule "$b")")，乙版$(codesign --verify -R="$want" "$b" 2> /dev/null && echo 合 || echo 不合)甲版的要求"
done

echo "--- 两个小程序，几份内容各不相同"
mkdir -p "$W/mic" "$W/key"
for n in 1 2; do
  for tool in mic key; do sed "s/__MARK__/$tool-$n/" "$here/$tool.swift" > "$W/$tool/$n.swift"; swiftc -swift-version 5 -O "$W/$tool/$n.swift" -o "$W/$tool/$n" 2>&1 | grep error: || true; done
  if [ ! -x "$W/mic/$n" ] || [ ! -x "$W/key/$n" ]; then echo "小程序没编出来，这一项就不看了"; continue; fi
  for kind in temp fixed short; do
    app=$W/mic/$kind$n.app; mkdir -p "$app/Contents/MacOS"; cp "$W/mic/$n" "$app/Contents/MacOS/MicTry"
    sed "s/__N__/$n/" "$here/mic.plist" > "$app/Contents/Info.plist"; cp "$W/key/$n" "$W/key/$kind$n"
    case $kind in temp) who=-;; fixed) who=main;; short) who=short;; esac
    sign "$who" "$app" > /dev/null || echo "$app 没签成"; [ $kind = short ] || sign "$who" "$W/key/$kind$n" --identifier org.example.keytry > /dev/null || echo "key $kind$n 没签成"
    echo "mic $kind${n}：指纹 $(hash "$app" | cut -c1-12)…，$(rule "$app")"
  done
done
[ ! -x "$W/key/1" ] || cp "$W/key/1" "$W/key/old"
[ ! -x "$W/key/old" ] || echo "用过期的证书签：$(sign old "$W/key/old" --identifier org.example.keytry || true) → $(codesign -dvv "$W/key/old" 2>&1 | grep -E '^(Signature=|Authority=)' | tr '\n' ' ')"
