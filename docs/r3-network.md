# R3 網路：做法、結果與事故處理步驟

給組員和報告用。時間都是台灣時間；AWS 帳號 ID、遊戲 IP 和玩家 IP 不寫進這份檔案。

所有指令都在 CloudShell 執行，先設定區域（雪梨）：

```bash
export AWS_DEFAULT_REGION=ap-southeast-2
```

| 項目 | 名稱或 ID |
|---|---|
| VPC（預設） | `vpc-06f110e90710deecd` |
| 遊戲主機的子網路 | `subnet-02bbb338327d9581b`（ap-southeast-2a） |
| 安全群組 | `luanti-game-sg`，`sg-03b1a614c35feabcf` |
| NACL（預設，三個子網路共用） | `acl-0517a8bfb35e8fda3` |
| Flow Logs | `fl-0f18ac1876a06ed27`，送到 `/team3/vpc-flow-logs` |

## 事故時先看這裡

### 安全群組規則被改，怎麼還原（E3）

**自動還原已打開（[#78](#安全群組自動還原78)），通常幾秒內會自己改回來。** 先跑第 1 步，如果只有 UDP 30000 就不用動手；沒有改回來，再照下面手動還原。

正確的傳入規則**只有一條**：

| 通訊協定 | 連接埠 | 來源 |
|---|---|---|
| UDP | 30000 | 0.0.0.0/0 |

沒有 TCP 22（SSH），管理主機一律用 Session Manager。

1. 看現在有哪些傳入規則：
   ```bash
   aws ec2 describe-security-group-rules --filters Name=group-id,Values=sg-03b1a614c35feabcf --query 'SecurityGroupRules[?!IsEgress].[SecurityGroupRuleId,IpProtocol,FromPort,ToPort,CidrIpv4]' --output text
   ```
2. UDP 30000 不見了，就加回來：
   ```bash
   aws ec2 authorize-security-group-ingress --group-id sg-03b1a614c35feabcf --protocol udp --port 30000 --cidr 0.0.0.0/0
   ```
3. 多了不該有的規則，就用第 1 步查到的 `sgr-` 開頭 ID 刪掉：
   ```bash
   aws ec2 revoke-security-group-ingress --group-id sg-03b1a614c35feabcf --security-group-rule-ids 多出來的規則ID
   ```
4. 再跑一次第 1 步，確認只剩 UDP 30000，並用遊戲客戶端連線。

2026-12-30 22:16 在正式的安全群組演練過第 1、2 步，從被刪到加回 4 秒（只算執行指令，不含發現問題和登入的時間）。第 3 步的手動指令還沒有實際跑過。

### 有人鬧場，怎麼封鎖和解除（E6）

1. 在 CloudWatch → Logs Insights 選 `/team3/vpc-flow-logs`，用[下面的查詢](#t20-用-flow-logs-查連線來源)找出來源 IP。
2. 確認那個 IP 沒有隊友在用。同一個 Wi‑Fi 的人共用一個對外 IP，會一起被擋。
3. 封鎖：
   ```bash
   aws ec2 create-network-acl-entry --network-acl-id acl-0517a8bfb35e8fda3 --ingress --rule-number 10 --protocol -1 --rule-action deny --cidr-block 要封鎖的IP/32
   ```
   第二個 IP 用編號 11，第三個用 12，都要小於 100 才會比放行規則先生效。
4. 檢查規則：
   ```bash
   aws ec2 describe-network-acls --network-acl-ids acl-0517a8bfb35e8fda3 --query 'NetworkAcls[0].Entries[?!Egress].[RuleNumber,RuleAction,CidrBlock]' --output text
   ```
5. 解除，編號要和封鎖時相同：
   ```bash
   aws ec2 delete-network-acl-entry --network-acl-id acl-0517a8bfb35e8fda3 --ingress --rule-number 10
   ```
   解除後再跑一次第 4 步，正常只剩 `100 allow` 和 `32767 deny`。

這幾步在 2026-12-29 演練過，結果見 [T21](#t21-用-nacl-封鎖指定-ip)。

## T06 安全群組只開遊戲埠

2026-12-28 建立，2026-12-29 測試完成，對應 #11。

```bash
aws ec2 create-security-group --group-name luanti-game-sg --description "Luanti game server UDP 30000 only" --vpc-id vpc-06f110e90710deecd --query GroupId --output text
aws ec2 authorize-security-group-ingress --group-id sg-03b1a614c35feabcf --protocol udp --port 30000 --cidr 0.0.0.0/0
```

結果：
- 傳入規則只有 UDP 30000，沒有 TCP 22（2026-12-29 09:53 查詢）。
- 用 Session Manager 登得進主機，容器 `luanti` 正在執行（09:53）。
- 遊戲客戶端連得進去，伺服器版本 5.18.1（09:49）。

![安全群組規則](evidence/card-11/1-security-group.png)
![Session Manager 登入](evidence/card-11/2-session-manager.png)

## T20 用 Flow Logs 查連線來源

2026-12-28 開啟，2026-12-29 測試完成，對應 #18。

放行和拒絕的流量都會記錄，每 60 秒彙整一次，保留 7 天。

```bash
# 日誌群組
aws logs create-log-group --log-group-name /team3/vpc-flow-logs
aws logs put-retention-policy --log-group-name /team3/vpc-flow-logs --retention-in-days 7

# Flow Logs 寫日誌用的 IAM 角色
cat > trust.json <<'JSON'
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"vpc-flow-logs.amazonaws.com"},"Action":"sts:AssumeRole"}]}
JSON
cat > policy.json <<'JSON'
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":["logs:CreateLogStream","logs:PutLogEvents","logs:DescribeLogGroups","logs:DescribeLogStreams"],"Resource":"*"}]}
JSON
ROLE_ARN=$(aws iam create-role --role-name luanti-flowlogs-role --assume-role-policy-document file://trust.json --query Role.Arn --output text)
aws iam put-role-policy --role-name luanti-flowlogs-role --policy-name write-flow-logs --policy-document file://policy.json

# 開啟 Flow Logs
aws ec2 create-flow-logs --resource-type VPC --resource-ids vpc-06f110e90710deecd --traffic-type ALL --max-aggregation-interval 60 --log-destination-type cloud-watch-logs --log-group-name /team3/vpc-flow-logs --deliver-logs-permission-arn $ROLE_ARN
```

查詢連到遊戲埠的來源 IP（`protocol = 17` 是 UDP）：

```
filter dstPort = 30000 and protocol = 17
| stats count(*) as records, sum(packets) as totalPackets by srcAddr, action
| sort totalPackets desc
```

結果：2026-12-29 09:54 查到測試電腦 09:49 的連線，來源 IP 和測試電腦的對外 IP 相同，動作是 ACCEPT，共 2304 個封包。

紀錄會晚一點才出現。演練時，剛發生不久的流量第一次查不到，約兩分鐘後再查就有了。

![查到連線來源](evidence/card-18/1-source-ip.png)

## T21 用 NACL 封鎖指定 IP

2026-12-29 演練完成，對應 #19。安全群組只能放行，不能拒絕特定 IP，所以封鎖要用 NACL。

桌機（玩家 `zxcv`）是被封鎖的一方，筆電（玩家 `qwer`，走手機熱點）是對照組。

| 時間 | 動作或現象 |
|---|---|
| 17:18:17 | 加上 10 號拒絕規則，封鎖桌機的 IP |
| 17:18:48 | 桌機逾時斷線，筆電仍正常遊玩 |
| 17:20:02 | 刪除 10 號規則 |
| 17:20:29 | 桌機重新連進遊戲 |

Flow Logs 也記到這次封鎖：桌機的 IP 有 356 個封包被 REJECT，筆電的 IP 全部是 ACCEPT。

![加上封鎖規則](evidence/card-19/1-block.png)
![桌機連線逾時](evidence/card-19/2-blocked-client.png)
![解除封鎖](evidence/card-19/3-unblock.png)
![主機的玩家進出紀錄](evidence/card-19/4-server-log.png)
![Flow Logs 拒絕紀錄](evidence/card-19/5-flow-logs-reject.png)

## 安全群組自動還原（#78）

2026-12-30 22:17 在正式的 `luanti-game-sg` 打開，現在是 `enforce`。R1 在 #66 同意。範本是 `cloudformation/r3-sg-heal.yaml`：規則被改時，CloudTrail 記錄 → EventBridge → Lambda 檢查，把規則改回只有 UDP 30000、傳出全部放行。

| 模式 | 做什麼 |
|---|---|
| `observe`（預設） | 只記錄會怎麼改，沒有修改安全群組的權限 |
| `enforce` | 真的還原，只能改指定的那一個安全群組 |

安裝（`observe`）：

```bash
aws cloudformation deploy --stack-name team3-r3-sg-heal --template-file cloudformation/r3-sg-heal.yaml --parameter-overrides SecurityGroupId=sg-03b1a614c35feabcf Mode=observe --capabilities CAPABILITY_IAM
```

- 打開還原：同一個指令，`Mode` 改成 `enforce`。
- **要正常修改規則時，先改回 `observe`**，不然會被改回去。
- 紀錄在日誌群組 `/aws/lambda/team3-r3-sg-heal`，時間是台灣時間。`result` 的意思：`OK_NO_ACTION` 規則正常、`WOULD_RESTORE` 需要還原但只記錄、`RESTORED` 已還原、`RESTORE_FAILED` 還原失敗，請照上面 E3 的步驟手動處理。

**測試結果**（2026-12-30，時間是 AWS 的紀錄，每種只測一次）

| 安全群組 | 情況 | 被改 | 還原 | 花多久 |
|---|---|---|---|---|
| 測試用 | 刪掉 UDP 30000 | 21:53:06 | 21:53:10 | 4 秒 |
| 測試用 | 多開 TCP 22 | 21:53:40 | 21:53:42 | 2 秒 |
| 測試用 | 來源改成單一 IP | 21:54:28 | 21:54:32 | 4 秒 |
| 正式 | 刪掉 UDP 30000 | 22:19:20 | 22:19:22 | 2 秒 |

![正式安全群組的還原紀錄](evidence/card-78/1-restore-log.png)

- 還原後沒有重複動作。測試用的安全群組和堆疊已刪除。
- 還原本身也算修改規則，R6 的告警可能會多響一次。
- 主機的安全群組整個被換掉時，這一份不會處理，見下面的 #83。
- 移除：刪除堆疊 `team3-r3-sg-heal`，不會影響安全群組現在的規則。

## 主機安全群組自動換回（#83）

2026-12-31 09:03 在正式主機打開，現在是 `enforce`。範本是 `cloudformation/r3-host-sg-heal.yaml`，跟 #78 是分開的堆疊。主機的安全群組被換掉、多加或移除時，換回只掛 `luanti-game-sg`。`Mode` 和 `result` 的意思跟 #78 一樣。

```bash
aws cloudformation deploy --stack-name team3-r3-sg-heal-host --template-file cloudformation/r3-host-sg-heal.yaml --parameter-overrides InstanceId=<主機 ID> NetworkInterfaceId=<主機網路介面 ID> SecurityGroupId=<安全群組 ID> Mode=observe --capabilities CAPABILITY_IAM
```

- 堆疊名稱要用 `team3-r3-sg-heal` 開頭，R6 的「誰做的」通知才會排除它。
- 主機重建後 ID 會變，要用新的 ID 更新這個堆疊。
- 要正常更換主機的安全群組時，先改回 `observe`。

**緊急停用**（不用 R3 的電腦，能登入組上 AWS 就可以）

1. 區域選雪梨 `ap-southeast-2`，打開 EventBridge 的「規則」，事件匯流排選 `default`。
2. 搜尋 `team3-r3-sg-heal-host`，選名稱開頭是 `team3-r3-sg-heal-host-ChangeRule` 的那一條，按「停用」。要恢復就按「啟用」。

名稱要有 `host`。`team3-r3-sg-heal-ChangeRule` 開頭的是 #78 的規則還原，不要停到。

**測試結果**（時間是 AWS 的紀錄，每種只測一次）

| 主機 | 情況 | 被改 | 換回 | 花多久 |
|---|---|---|---|---|
| 測試用 | 換成別的 | 12/30 23:41:01 | 23:41:05 | 4 秒 |
| 測試用 | 多加一個 | 12/30 23:41:32 | 23:41:34 | 2 秒 |
| 測試用 | 用 ModifyInstanceAttribute 換掉 | 12/30 23:42:16 | 23:42:20 | 4 秒 |
| 正式（關機中） | 換成別的 | 12/31 09:09:04 | 09:09:07 | 3 秒 |

![測試主機的換回紀錄](evidence/card-83/1-test-host-log.png)
![正式主機的換回紀錄](evidence/card-83/2-game-host-log.png)

- 換回後沒有重複動作。測試用的主機、安全群組和堆疊已刪除。
- 「全部移除」只用假資料測過，沒有在 AWS 上測。
- 主機的安全群組被換掉時，`team3-sg-changed` 告警不會響，它只看規則。

## 重建環境

現有的安全群組和 Flow Logs 是用上面的指令建的。要重建時，可以改用範本 `cloudformation/r3-network.yaml` 一次建好安全群組、日誌群組、IAM 角色和 Flow Logs：

```bash
aws cloudformation deploy --stack-name team3-r3-network --template-file cloudformation/r3-network.yaml --parameter-overrides VpcId=要使用的VPC --capabilities CAPABILITY_NAMED_IAM
```

- 這份範本還沒有實際建立過堆疊。
- 範本用的名稱和現有資源相同，現有的還在時，建立會因為同名而失敗。
- 範本多加了 `Project`、`Owner` 標籤，其他設定和現有資源相同。
- 重建後安全群組 ID 會變，要把新的 ID 給 R2 填進主機範本，也要更新這份文件。
- 封鎖規則是事故時才加的，不在範本裡。

## 限制

- 安全群組規則（#78）和主機掛的安全群組（#83）會自動還原，封鎖 IP 還是手動。
- NACL 由三個子網路共用，封鎖規則會同時作用在三個子網路。
