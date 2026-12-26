# QuotaFloat

一个轻量、原生的 macOS 菜单栏工具，用来实时显示 **Codex** 和 **Antigravity（反重力）** 的剩余额度与重置倒计时。

- 顶部状态栏常驻简洁百分比：`C 9% · G 72%`（悬停查看倒计时 tooltip）
- 左键点击展开详情面板（Codex 5h/周额度 + Antigravity Gemini 与 Claude/GPT 双组额度）
- 右键点击打开快捷菜单（立即刷新 / 打开配置目录 / 退出）
- 零第三方依赖，纯 Swift + AppKit + SwiftUI 原生编译

## 下载与安装（macOS 13+，Apple Silicon）

1. 前往 [Releases](../../releases) 下载 `QuotaFloat-macOS-arm64.zip` 并解压，将 `QuotaFloat.app` 拖入「应用程序」（`/Applications`）。
2. 因为未进行 Apple 开发者公证签名，首次打开若提示「已损坏 / 无法验证开发者」，在终端运行：

```bash
xattr -cr /Applications/QuotaFloat.app
```

## 数据来源说明

### Codex 额度（自动读取）
直接扫描本地 `~/.codex/sessions/**/*.jsonl` 中最新的 `rate_limits` 记录，无需登录或配置。

### Antigravity（反重力）额度
安装官方 `agy` CLI 并登录一次即可自动通过 `agy usage --json` 读取（CLI 平时不驻留后台内存）：

```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
```

不安装 CLI 也可以点击菜单栏面板右上角 `✎` 手动录入剩余百分比和重置时间，数据保存在 `~/.quota-float/config.json`。

## 本地编译

```bash
chmod +x build.sh
./build.sh
# 编译并直接安装到 /Applications：
INSTALL_TO_APPLICATIONS=1 ./build.sh
```

## 隐私说明

本工具仅在本地运行：
- 不会读取或上传任何登录凭据（如 `auth.json`）
- 不会向任何第三方服务器发送数据
- 缓存与手动配置仅保存在本地 `~/.quota-float/`
