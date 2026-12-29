#!/bin/bash
# R4 世界存檔備份腳本（對應 #4）
# 安裝於主機 /opt/backup-world.sh；cron 每 10 分鐘執行（配合 R5 #36 備份中斷告警）；用主機 IAM 角色上傳，免金鑰
set -euo pipefail
BUCKET="luanti-r4-backup-backupbucket-jnpxckwnm5h1"       # #1 的備份桶
TMP="/tmp/world-$(date +%Y%m%d-%H%M%S).tar.gz"            # 暫存檔，檔名帶時間戳
# 打包世界存檔。世界活躍時 tar 會回 1（檔案邊讀邊變），這屬正常、備份仍可用 → 容忍；
# 回 2 以上才是真正錯誤，照樣讓 set -e 中止。
tar -czf "$TMP" -C /data/luanti worlds || [ $? -eq 1 ]   # 打包；容忍 tar 的 file-changed 警告
aws s3 cp "$TMP" "s3://$BUCKET/world/"                    # 上傳到備份桶
rm -f "$TMP"                                              # 清暫存
echo "backup done -> s3://$BUCKET/world/$(basename "$TMP")"
# 上傳成功後回報 CloudWatch 自訂指標；R5 的備份中斷告警(#36)靠這個判斷備份是否正常
aws cloudwatch put-metric-data --region ap-southeast-2 --namespace Team3/Luanti --metric-name BackupSuccess --value 1