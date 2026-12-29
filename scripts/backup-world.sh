#!/bin/bash
# R4 世界存檔備份腳本（對應 #4）
# 安裝於主機 /opt/backup-world.sh；cron 每 10 分鐘執行（配合 R5 #36 備份中斷告警）；用主機 IAM 角色上傳，免金鑰
set -euo pipefail
BUCKET="luanti-r4-backup-backupbucket-jnpxckwnm5h1"       # #1 的備份桶
TMP="/tmp/world-$(date +%Y%m%d-%H%M%S).tar.gz"            # 暫存檔，檔名帶時間戳
# 打包世界存檔。世界活躍時遊戲在寫 SQLite，tar 可能回 1（file changed as we read it），
# 那份存檔可能不完整，所以不直接忽略，而是等 5 秒重試、最多 3 次，盡量拿到乾淨的一份；
# 3 次都失敗、或遇到真正錯誤（rc≥2）才放棄，不留可能壞掉的備份。
attempt=0
until tar -czf "$TMP" -C /data/luanti worlds; do
  rc=$?
  attempt=$((attempt + 1))
  if [ "$rc" -ne 1 ] || [ "$attempt" -ge 3 ]; then
    echo "tar 失敗（rc=$rc，第 $attempt 次），放棄這次備份" >&2
    exit "$rc"
  fi
  echo "tar 遇到檔案變動，等 5 秒重試（第 $attempt 次）" >&2
  sleep 5
done
aws s3 cp "$TMP" "s3://$BUCKET/world/"                    # 上傳到備份桶
rm -f "$TMP"                                              # 清暫存
echo "backup done -> s3://$BUCKET/world/$(basename "$TMP")"
# 上傳成功後回報 CloudWatch 自訂指標；R5 的備份中斷告警(#36)靠這個判斷備份是否正常
aws cloudwatch put-metric-data --region ap-southeast-2 --namespace Team3/Luanti --metric-name BackupSuccess --value 1