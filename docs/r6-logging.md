# R6 紀錄稽核：做法與結果

給組員和報告用。時間都是台灣時間；AWS 帳號 ID 和玩家 IP 不寫進這份檔案。

## T16 伺服器紀錄送到 CloudWatch Logs

2026-12-29 確認完成，對應 #22。

- 遊戲主機的 `/data/luanti/debug.txt` 由 R5 的 CloudWatch agent 送到日誌群組 `/team3/luanti`（雪梨 ap-southeast-2），保留 30 天。
- 日誌群組由 `cloudformation/r5-monitoring.yaml` 建立，不要用同名再建一次。
- 用 `"joins game"` 搜尋，看得到當天四筆玩家加入紀錄：08:40:59、09:49:12、14:07:22、14:32:24。
- 玩家離開的紀錄還沒有另外確認。

![玩家加入紀錄](evidence/card-22/1-join-logs.png)

## T17 把「玩家加入」變成數字

2026-12-29 在主控台建立，對應 #22。

| 欄位 | 設定 |
|---|---|
| 日誌群組 | `/team3/luanti` |
| 篩選器名稱 | `team3-player-joins` |
| 篩選模式 | `"joins game"` |
| 指標命名空間 | `Team3/Luanti` |
| 指標名稱 | `PlayerJoins` |
| 指標值 | 1 |
| 預設值 | 0 |
| 維度 | 不加 |

- 結果：`PlayerJoins` 在 15:05 出現數值 1。
- 名稱要和 R5 儀表板的「玩家加入次數」一致，改名前先跟 R5 說。
- 篩選器只計算建立之後的紀錄，之前的不會補算。
- R5 的儀表板有沒有顯示數字，等 R5 在 #22 驗收。

![篩選器設定上半](evidence/card-22/2-filter-settings-1.png)
![篩選器設定下半](evidence/card-22/3-filter-settings-2.png)
![PlayerJoins 數值](evidence/card-22/4-playerjoins-value.png)

篩選器不見時，用這個指令重建（在 CloudShell 執行）。這個指令還沒有實際跑過，現在的篩選器是在主控台建立的：

```bash
aws logs put-metric-filter --region ap-southeast-2 \
  --log-group-name /team3/luanti \
  --filter-name team3-player-joins \
  --filter-pattern '"joins game"' \
  --metric-transformations metricName=PlayerJoins,metricNamespace=Team3/Luanti,metricValue=1,defaultValue=0
```
