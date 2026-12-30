#!/usr/bin/env python3
"""R6 演練查詢：一次列出 E1～E4 是誰、幾點做的。只查詢，不會改 AWS 任何東西。
在 AWS CloudShell 執行：
  python3 r6-query.py        查最近 3 小時
  python3 r6-query.py 24     查最近 24 小時
  python3 r6-query.py 24 all 連自己組員的操作也列出來
預設只列出「不是自己組」的操作，自己組的只顯示筆數。
"""
import csv, json, subprocess, sys, time
from datetime import datetime, timedelta, timezone

REGION = "ap-southeast-2"
GROUP = "/team3/luanti/cloudtrail"
# 自己組平常用的角色；不在這裡面的都當成要注意的操作
OURS = ("AccountFullAccessRole", "AWSServiceRoleFor", "luanti-team3-host-role",
        "team3-r3-sg-heal")  # R3 的防火牆自動還原（#78）
EVENTS = {
    "StopInstances": ("E1", "關主機"),
    "RebootInstances": ("E1", "重開主機"),
    "TerminateInstances": ("E1", "刪除主機"),
    "SendCommand": ("E2", "對主機下指令"),
    "AuthorizeSecurityGroupIngress": ("E3", "新增防火牆傳入規則"),
    "RevokeSecurityGroupIngress": ("E3", "移除防火牆傳入規則"),
    "AuthorizeSecurityGroupEgress": ("E3", "新增防火牆傳出規則"),
    "RevokeSecurityGroupEgress": ("E3", "移除防火牆傳出規則"),
    "ModifySecurityGroupRules": ("E3", "修改防火牆規則"),
    "ModifyInstanceAttribute": ("E3", "修改主機設定（可能換防火牆）"),
    "ModifyNetworkInterfaceAttribute": ("E3", "修改網卡設定（可能換防火牆）"),
    "DeleteObject": ("E4", "刪除備份檔"),
    "DeleteObjects": ("E4", "批次刪除備份檔"),
}


def who(e):
    u = e.get("userIdentity") or {}
    arn = u.get("arn") or ""
    if "/" in arn:
        return arn.split("/", 1)[1]          # 不印帳號 ID
    if arn.endswith(":root"):
        return "root"
    return u.get("userName") or u.get("invokedBy") or u.get("type") or "不明"


def items(x):
    return (x or {}).get("items") or [] if isinstance(x, dict) else (x or [])


def what(e):
    p = e.get("requestParameters") or {}
    out = []
    if p.get("documentName"):
        out.append(p["documentName"].split("/")[-1])
    if isinstance(p.get("instanceIds"), list):
        out += p["instanceIds"]
    out += [i.get("instanceId", "") for i in items(p.get("instancesSet"))]
    for k in ("instanceId", "networkInterfaceId", "groupId", "groupName"):
        if isinstance(p.get(k), str):
            out.append(p[k])
    for r in items(p.get("ipPermissions")):
        src = [c.get("cidrIp", "") for c in items(r.get("ipRanges"))]
        proto = "全部" if str(r.get("ipProtocol")) == "-1" else str(r.get("ipProtocol"))
        out.append(f"{proto} {r.get('fromPort', '')}-{r.get('toPort', '')} {' '.join(src)}".strip())
    keys = [p["key"]] if p.get("key") else [
        r["ARN"].split("/", 1)[1] for r in e.get("resources") or []
        if "/" in (r.get("ARN") or "")]
    out += keys
    if p.get("versionId"):
        out.append("永久刪除指定版本")
    return " ".join(dict.fromkeys(x for x in out if x))   # 去掉重複


def main():
    args = sys.argv[1:]
    show_all = "all" in args
    args = [a for a in args if a != "all"]
    try:
        hours = float(args[0]) if args else 3
        if hours <= 0:
            raise ValueError
    except ValueError:
        sys.exit("小時數要填大於 0 的數字，例如：python3 r6-query.py 3")
    pattern = "{ " + " || ".join(f'($.eventName = "{n}")' for n in EVENTS) + " }"
    start = int((time.time() - hours * 3600) * 1000)
    r = subprocess.run(
        ["aws", "logs", "filter-log-events", "--region", REGION, "--log-group-name", GROUP,
         "--start-time", str(start), "--filter-pattern", pattern, "--output", "json"],
        capture_output=True, text=True)
    if r.returncode:
        sys.exit("查詢失敗，請把這段截圖：\n" + r.stderr.strip())
    tw = timezone(timedelta(hours=8))
    rows, seen = [], set()
    for ev in json.loads(r.stdout or "{}").get("events", []):
        e = json.loads(ev["message"])
        if e.get("eventID") in seen:
            continue
        seen.add(e.get("eventID"))
        code, name = EVENTS[e["eventName"]]
        t = datetime.strptime(e["eventTime"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
        rows.append([code, t.astimezone(tw).strftime("%Y-%m-%d %H:%M:%S"), who(e), name, what(e),
                     "失敗 " + e["errorCode"] if e.get("errorCode") else "成功"])
    rows.sort(key=lambda x: x[1])
    total = len(rows)
    if not show_all:
        rows = [x for x in rows if not x[2].startswith(OURS)]
    print(f"最近 {hours:g} 小時（台灣時間）")
    if show_all:
        print(f"全部操作：{total} 筆\n")
    else:
        print(f"不是自己組做的：{len(rows)} 筆")
        print(f"自己組做的：{total - len(rows)} 筆（沒有列出，要看就在後面加 all）\n")
    for c, t, w, n, d, ok in rows:
        print(f"[{c}] {t}  {n}  {ok}\n     誰：{w}\n     對象：{d or '無'}\n")
    if not rows:
        print("沒有要列出的操作。剛發生的事約 5 分鐘後才查得到，請稍後再查。")
        return
    with open("r6-result.csv", "w", newline="", encoding="utf-8-sig") as f:
        csv.writer(f).writerows([["事故", "台灣時間", "誰", "做了什麼", "對象", "結果"]] + rows)
    print("已存成 r6-result.csv，可以用 Excel 打開。")


if __name__ == "__main__":
    main()
