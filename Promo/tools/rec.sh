#!/bin/zsh
# rec.sh start NAME | rec.sh stop
S="${PROMO_WORK:-$(cd "$(dirname "$0")/.." && pwd)/work}"
if [[ $1 == start ]]; then
  nohup xcrun simctl io 07AFAA54-AE33-498F-A26A-DCAB9ADDFD8B recordVideo --codec=h264 --force $S/raw/$2.mp4 > $S/raw/$2.log 2>&1 &
  echo $! > $S/raw/rec.pid; sleep 1.5; echo started $2
else
  kill -INT $(cat $S/raw/rec.pid); sleep 2; ls -la $S/raw/*.mp4 | tail -1
fi
