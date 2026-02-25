# monitor-2026-02-25

服务器健康监控脚本项目。

## 功能

- `health-check.sh`
  - 检查 CPU / 内存 / 磁盘使用率
  - 检查 `mihomo` 服务状态
  - 通过 mihomo 代理测试 `api.telegram.org` 连通性
  - 检查 `openclaw-gateway` 进程与 `18789` 端口监听
  - 检查 noVNC（`websockify`）运行状态
  - 读取最近一次 OpenClaw 会话时间与 token 消耗
  - 从 mihomo 配置中解析订阅剩余流量与到期时间
  - 输出结构化 Markdown 报告到 `reports/YYYY-MM-DD.md`
  - 异常时自动调用 `alert.sh` 告警

- `alert.sh`
  - 通过 OpenClaw 的 Telegram 通道发送告警
  - 支持 `--test` 发送测试消息

## 手动运行

```bash
~/monitor/health-check.sh
```

## 手动告警测试

```bash
~/monitor/alert.sh --test
```

## 定时任务（每日 08:00）

```cron
0 8 * * * /home/zhuangba/monitor/health-check.sh >/home/zhuangba/monitor/reports/last-cron.log 2>&1
```

## 目录结构

```text
monitor/
├── health-check.sh
├── alert.sh
├── reports/
├── README.md
└── LICENSE
```
