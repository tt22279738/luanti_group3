#!/bin/bash
# R4 世界存檔備份腳本（對應 #4）
# 安裝於主機 /opt/backup-world.sh；cron 每小時執行；用主機 IAM 角色上傳，免金鑰
set -euo pipefail
BUCKET="luanti-r4-backup-backupbucket-jnpxckwnm5h1"       # #1 的備份桶
TMP="/tmp/world-$(date +%Y%m%d-%H%M%S).tar.gz"            # 暫存檔，檔名帶時間戳
tar -czf "$TMP" -C /data/luanti worlds                   # 打包世界存檔
aws s3 cp "$TMP" "s3://$BUCKET/world/"                    # 上傳到備份桶
rm -f "$TMP"                                              # 清暫存
echo "backup done -> s3://$BUCKET/world/$(basename "$TMP")"