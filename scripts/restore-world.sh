#!/bin/bash
# R4 世界存檔還原腳本（E5 半自動還原，對應 #4 的 E5 runbook）
# 用途：主機或存檔壞掉／被刪時，從 S3 備份桶拉一份存檔還原。
# 半自動：預設自動挑「最新一份」備份；覆蓋前先停服並把現有存檔安全備份起來；
#         覆蓋前停下來讓你確認（除非加 --yes）；還原後自動驗證容器有沒有讀到世界。
# 設計目標：把停服時間壓到最短——會變動的步驟（下載）在停容器「之前」先做完。
set -euo pipefail

BUCKET="luanti-r4-backup-backupbucket-jnpxckwnm5h1"   # #1 的備份桶，跟 backup-world.sh 同一個
REGION="ap-southeast-2"
CONTAINER="luanti"                                     # 遊戲容器名稱
DATA_DIR="/data/luanti"                                # 存檔掛載點；worlds/ 在這底下（tar 解開也會產生 worlds/）
PUID=1000; PGID=1000                                   # linuxserver 映像預設的檔案擁有者，chown 要對齊才讀得到

ASSUME_YES=0
KEY=""                                                 # 指定要還原的備份檔名（world/ 底下的物件），空=用最新一份

usage() { echo "用法：sudo $0 [備份檔名] [--yes]   例：sudo $0 world-20261229-055411.tar.gz"; exit 0; }
while [ $# -gt 0 ]; do
  case "$1" in
    --yes|-y) ASSUME_YES=1 ;;                          # 跳過確認，給排程或演練用
    -h|--help) usage ;;
    *) KEY="$1" ;;                                      # 第一個非旗標參數＝指定要還原的那一份
  esac
  shift
done

# 1) 決定要還原哪一份：沒指定就自動抓 world/ 底下「最新一份」
#    解題邏輯：aws s3 ls 依檔名時間戳排序，sort 後 tail -1 就是最新，awk 第 4 欄是檔名
if [ -z "$KEY" ]; then
  KEY="$(aws s3 ls "s3://$BUCKET/world/" --region "$REGION" | sort | tail -1 | awk '{print $4}')"
fi
[ -n "$KEY" ] || { echo "備份桶裡找不到任何存檔，無法還原" >&2; exit 1; }
echo "準備還原：s3://$BUCKET/world/$KEY"
echo "（最近幾份供參考）"; aws s3 ls "s3://$BUCKET/world/" --region "$REGION" | sort | tail -5

# 2) 確認關卡：這一步會覆蓋現有存檔，停下來讓人看清楚（--yes 才跳過）
if [ "$ASSUME_YES" -ne 1 ]; then
  read -r -p "確認要停服並用這份覆蓋現有世界？(yes/N) " ans
  [ "$ans" = "yes" ] || { echo "已取消，沒有動到任何東西"; exit 0; }
fi

# 3) 先下載再停服：下載是耗時且可失敗的步驟，放在停容器「之前」，把停機時間壓到最短
TMP="/tmp/restore-$KEY"
aws s3 cp "s3://$BUCKET/world/$KEY" "$TMP" --region "$REGION"

STAMP="$(date +%Y%m%d-%H%M%S)"
echo "=== 停服開始 $STAMP（台灣時間請自行對照）==="
sudo docker stop "$CONTAINER"                          # 停容器，避免解壓時遊戲還在寫檔

# 4) 安全備份現有存檔：先搬走不刪，萬一這份也壞了還能回滾（存檔若已被刪就跳過）
if [ -d "$DATA_DIR/worlds" ]; then
  sudo mv "$DATA_DIR/worlds" "$DATA_DIR/worlds.before-restore-$STAMP"
  echo "現有存檔已搬到 $DATA_DIR/worlds.before-restore-$STAMP（回滾用）"
fi

# 5) 解壓還原：tar 內含 worlds/，解到 DATA_DIR 會重建 worlds/
sudo tar -xzf "$TMP" -C "$DATA_DIR"

# 6) 修擁有者：容器用 PUID/PGID 讀檔，擁有者不對會讀不到世界
sudo chown -R "$PUID:$PGID" "$DATA_DIR/worlds"

# 7) 啟動容器
sudo docker start "$CONTAINER"
echo "=== 已重新啟動，停服到此結束 ==="

# 8) 自動驗證：等幾秒讓容器讀世界，log 有 listening 才算真的起來
sleep 5
if sudo docker logs --tail 40 "$CONTAINER" 2>&1 | grep -q "listening on"; then
  echo "✓ 還原成功：容器已讀到世界並開始監聽"
  echo "  確認遊戲沒問題後，可刪安全備份：sudo rm -rf $DATA_DIR/worlds.before-restore-$STAMP"
  rm -f "$TMP"
else
  echo "✗ 還原後沒看到監聽訊息，請查 sudo docker logs $CONTAINER" >&2
  echo "  回滾：sudo docker stop $CONTAINER && sudo rm -rf $DATA_DIR/worlds && \\" >&2
  echo "        sudo mv $DATA_DIR/worlds.before-restore-$STAMP $DATA_DIR/worlds && sudo docker start $CONTAINER" >&2
  exit 1
fi
