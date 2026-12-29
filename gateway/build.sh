#!/bin/sh
# 构建网关：下载固定版本依赖（校验 sha256）+ 编译 Java 垫片/worker。
set -eu
cd "$(dirname "$0")"
mkdir -p lib .build/classes

fetch() {
  url="$1"; file="$2"; hash="$3"
  if [ ! -f "lib/$file" ]; then
    echo "下载 $file"
    curl -fsSL -o "lib/$file.part" "$url"
    mv "lib/$file.part" "lib/$file"
  fi
  echo "$hash  lib/$file" | sha256sum -c - >/dev/null
}

M=https://repo1.maven.org/maven2
fetch $M/com/google/code/gson/gson/2.11.0/gson-2.11.0.jar gson-2.11.0.jar 57928d6e5a6edeb2abd3770a8f95ba44dce45f3b23b7a9dc2b309c581552a78b
fetch $M/com/squareup/okhttp3/okhttp/4.12.0/okhttp-4.12.0.jar okhttp-4.12.0.jar b1050081b14bb7a3a7e55a4d3ef01b5dcfabc453b4573a4fc019767191d5f4e0
fetch $M/com/squareup/okio/okio-jvm/3.9.1/okio-jvm-3.9.1.jar okio-jvm-3.9.1.jar fe6fe91378f9bfa7b08c3864828ce418005cf28acca12e8847eb65c565c37500
fetch $M/org/jsoup/jsoup/1.18.1/jsoup-1.18.1.jar jsoup-1.18.1.jar 3bb5b0ec02998abe45a51f37d7ce67c3068b4ccd4ab63c965929ec5074d64e91
fetch $M/org/json/json/20240303/json-20240303.jar json-20240303.jar 3cf6cd6892e32e2b4c1c39e0f52f5248a2f5b37646fdfbb79a66b46b618414ed
fetch $M/org/apache/commons/commons-lang3/3.17.0/commons-lang3-3.17.0.jar commons-lang3-3.17.0.jar 6ee731df5c8e5a2976a1ca023b6bb320ea8d3539fbe64c8a1d5cb765127c33b4
fetch $M/org/jetbrains/kotlin/kotlin-stdlib/2.0.21/kotlin-stdlib-2.0.21.jar kotlin-stdlib-2.0.21.jar f31cc53f105a7e48c093683bbd5437561d1233920513774b470805641bedbc09
fetch $M/org/jetbrains/annotations/24.1.0/annotations-24.1.0.jar annotations-24.1.0.jar 27a770dc7ce50500918bb8c3c0660c98290630ec796b5e3cf6b90f403b3033c6

if [ ! -f lib/dex-tools-v2.4.jar ]; then
  echo "下载 dex2jar"
  curl -fsSL -o .build/dex-tools.zip \
    https://github.com/pxb1988/dex2jar/releases/download/v2.4/dex-tools-v2.4.zip
  echo "ee7c45eb3c1d2474a6145d8d447e651a736a22d9664b6d3d3be5a5a817dda23a  .build/dex-tools.zip" \
    | sha256sum -c - >/dev/null
  unzip -qo .build/dex-tools.zip -d .build
  cp .build/dex-tools-v2.4/lib/*.jar lib/
fi

# Android 版 org.json（AOSP libcore，Apache-2.0）：
# 标准 org.json 的 getString 碰到数字会抛
# `JSONObject["vodId"] is not a string (Integer : 148825)`，
# 安卓版会转成字符串再返回，大量插件就吃这一口。
# 打成 gateway.jar 后排在 classpath 最前，盖掉 lib 里的标准 json。
#
# 拉取失败**不阻断构建**（2026-12-30 改）：原来一行拉不到就
# exit 1，Google 源码站一抖整个部署就失败、面板上还看不出原因。
# 现在退一步用标准 org.json 照常出镜像，只是少数插件会回到
# “vodId is not a string”，日志里大字写明。
OJ_REV=6b815ed6cde82df78ed12a60e4b9acfcc3fe9412
OJ_FILES="JSON JSONObject JSONArray JSONTokener JSONStringer JSONException"
mkdir -p java/src/org/json
OJ_OK=1
for f in $OJ_FILES; do
  if curl -fsSL "https://android.googlesource.com/platform/libcore/+/$OJ_REV/json/src/main/java/org/json/$f.java?format=TEXT" \
       | base64 -d > "java/src/org/json/$f.java" \
     && grep -q "package org.json;" "java/src/org/json/$f.java"; then
    continue
  fi
  OJ_OK=0
  break
done
if [ "$OJ_OK" = "1" ]; then
  echo "org.json（安卓语义）已就位"
else
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  echo "警告：安卓版 org.json 拉取失败，本次用标准 org.json 构建。"
  echo "影响：少数插件会报 vodId is not a string，其余照常，不影响启动。"
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  rm -rf java/src/org/json
fi

CP=$(ls lib/*.jar | tr '\n' ':')
find java/src -name '*.java' > .build/sources.txt
javac -encoding UTF-8 -cp "$CP" -d .build/classes @.build/sources.txt
jar --create --file gateway.jar -C .build/classes .
echo "构建完成: gateway.jar + lib/"
