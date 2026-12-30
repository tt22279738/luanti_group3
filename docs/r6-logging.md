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
- R5 的儀表板有顯示這個數字，R5 已在 #22 驗收。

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

## T18 安全群組被改時自動通知

2026-12-29 在主控台建立，對應 #54。CloudTrail 線索的設定見 #44。

**篩選器**（日誌群組 `/team3/luanti/cloudtrail`）

| 欄位 | 設定 |
|---|---|
| 篩選器名稱 | `team3-sg-changes` |
| 指標命名空間 | `Team3/Luanti` |
| 指標名稱 | `SGChanges` |
| 指標值 | 1 |
| 預設值 | 0 |
| 維度 | 不加 |

篩選模式，包含規則的新增、移除和修改：

```
{ ($.eventName = AuthorizeSecurityGroupIngress) || ($.eventName = AuthorizeSecurityGroupEgress) || ($.eventName = RevokeSecurityGroupIngress) || ($.eventName = RevokeSecurityGroupEgress) || ($.eventName = ModifySecurityGroupRules) }
```

**告警**

| 欄位 | 設定 |
|---|---|
| 名稱 | `team3-sg-changed` |
| 條件 | 1 分鐘內 `SGChanges` 總和 >= 1 |
| 遺失資料 | 視為良好 |
| 通知 | 警示中時送到 R5 的 `team3-alerts`（信箱和 Slack） |

- 不設「恢復」通知：告警變回正常，不代表規則已經改回來。
- 要收信的組員，需自己到 SNS 的 `team3-alerts` 訂閱並確認。

**測試結果**（用沒有接到主機的安全群組 `team3-r6-alarm-test`）

- 第一次：15:57:01 新增規則，15:58 Slack 收到通知。CloudTrail 事件歷史記錄查得到是誰、幾點改的。
- 第二次：16:19 信箱收到通知。
- 測試群組已刪除。

![篩選器](evidence/card-54/1-filter.png)
![告警名稱與通知](evidence/card-54/2-alarm-action.png)
![告警條件](evidence/card-54/3-alarm-condition.png)
![Slack 通知](evidence/card-54/4-slack.png)
![email 通知](evidence/card-54/5-email.png)
![是誰、幾點改的](evidence/card-54/6-who-when.png)

**告警響了怎麼查**：CloudTrail →「事件歷史記錄」，用事件名稱（例如 `AuthorizeSecurityGroupIngress`）搜尋，看使用者名稱和事件時間，再通知 R3 恢復規則。

## T19 記錄誰刪了備份檔

2026-12-29 在主控台設定，2026-12-30 測試完成，對應 #57。

一般的 CloudTrail 紀錄不包含「檔案被刪」，要另外開啟 S3 資料事件。

| 欄位 | 設定 |
|---|---|
| 線索 | `team3-luanti-audit-trail` |
| 資料事件類型 | S3 |
| 選取器名稱 | `r4-backup-write` |
| 範圍 | 只有 R4 的備份桶（`resources.ARN` 開頭是備份桶） |
| 條件 | `readOnly` 等於 `false`，只記上傳和刪除，不記讀取 |
| 費用 | 每 10 萬筆 US$0.10 |

**測試結果**

- 上傳：2026-12-29 17:00:04，主機角色 `luanti-team3-host-role` 上傳 `world-20261229-090001.tar.gz`，有記錄到。
- 刪除：2026-12-30 17:05:41，R6 刪除測試檔 `r6-test/delete-me.txt`，有記錄到。測試前 R4 在 #70 同意，沒有動到 `world/` 的備份。

![資料事件設定](evidence/card-57/1-data-events.png)
![上傳有被記錄](evidence/card-57/2-put-object.png)
![刪除有被記錄](evidence/card-57/3-delete-object.png)

**注意**：資料事件不會出現在 CloudTrail 的「事件歷史記錄」，要到 CloudWatch 的 `/team3/luanti/cloudtrail` 查。

## 出事時怎麼查是誰、幾點

`scripts/r6-query.py` 會一次列出 E1～E4 的操作，只查詢，不會改 AWS。先上傳到 CloudShell，再執行：

```bash
python3 r6-query.py 3        # 最近 3 小時，只列不是自己組做的
python3 r6-query.py 3 all    # 連自己組的也列出來
```

- 結果會存成 `r6-result.csv`，可以用 Excel 開。每次執行會蓋掉上一次的檔案。
- 紀錄大約晚 5 分鐘才查得到，查不到就等一下再查。
- 「成功」是指令有送出。E2 有沒有真的執行成功，要看 Systems Manager 的 Run Command 命令歷史記錄。
- 用角色名稱判斷是不是自己組。攻擊手如果用了自己組的角色，要加 `all` 才看得到。
- 結果含使用者 ID，貼到公開的地方前要先遮住。
- 2026-12-30 在 CloudShell 實際跑過，還沒有用真的攻擊紀錄測過。
