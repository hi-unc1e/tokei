# Tokei 多设备数据同步 — 配置指南

交互式引导用户完成 Tokei 多设备同步的全部配置。

## 触发

用户说 "setup tokei"、"配置 tokei 同步"、"tokei sync setup"、"设置用量同步" 时触发。

## 架构说明

- 每台设备独立运行 `usage.30s.py` 采集本机 AI 用量，生成 `<device_id>.json`
- 所有设备通过一个 **私有 Git 仓库** (`~/.tokei/sync/`) 同步数据
- Mac 端 Tokei.app 聚合所有设备数据展示；Linux 端通过 crontab 自动采集+推送
- 采集脚本从 `https://github.com/hi-unc1e/tokei/releases/latest/download/usage.30s.py` 下载

## 执行流程

### 1. 确认同步范围

先说明会同步设备名、时间分布、模型、Token 用量、费用和部分额度汇总。新版会移除原始项目名、会话标识和错误文本，旧提交可能仍含历史信息。仅在用户愿意将这些数据放入指定的私有 Git 仓库后配置。不要打印令牌、日志正文或仓库凭据，也不要把个人访问令牌放在 URL 中。

```bash
which git >/dev/null 2>&1 && echo "✅ git" || echo "❌ git"
which python3 >/dev/null 2>&1 && echo "✅ python3" || echo "❌ python3"
which gh >/dev/null 2>&1 && echo "✅ gh CLI" || echo "⚠️ gh CLI 未安装(可选，手动配置也行)"
[ -d ~/.tokei/sync/.git ] && echo "✅ 同步仓库已存在" || echo "⏳ 同步仓库未配置"
[ -f ~/.tokei/config.json ] && echo "✅ 本机配置存在" || echo "⏳ 本机未配置"
crontab -l 2>/dev/null | grep -q tokei && echo "✅ crontab 已配置" || echo "⏳ crontab 未配置"
```

如果缺少 git 或 python3，提示安装后继续。

### 步骤 2: 安装采集脚本

```bash
mkdir -p ~/.tokei
curl -fsSL https://github.com/hi-unc1e/tokei/releases/latest/download/usage.30s.py -o ~/.tokei/usage.30s.py
chmod +x ~/.tokei/usage.30s.py
echo "✅ 采集脚本已安装"
```

### 步骤 3: 配置同步仓库

判断当前场景：

**场景 A — 首台设备（需要创建仓库）：**

```bash
# 有 gh CLI
gh repo create tokei-sync --private
git clone $(gh repo view tokei-sync --json sshUrl -q .sshUrl) ~/.tokei/sync

# 没有 gh CLI — 提示用户手动在 GitHub 创建私有仓库 tokei-sync，然后：
git clone git@github.com:<用户名>/tokei-sync.git ~/.tokei/sync
```

- 首台设备使用专用私有仓库，初始化 README 并确认默认分支为 `main`。可由用户在 GitHub 创建，或在获准后执行 `gh repo create tokei-sync --private --add-readme`。用 `gh repo view OWNER/tokei-sync --json visibility,defaultBranchRef` 确认实际可见性和分支。
- 已有设备使用用户指定的同一仓库，SSH 或 HTTPS 地址须与获取和推送地址都一致。不要把代码仓库用作数据仓库。若当前登录状态无法证明它是私有仓库，先由仓库所有者核实。

### 3. 配置设备

**Mac** 在 Tokei 设置中开启多设备同步，选择专用仓库目录。不需要另设定时任务。

**远程 Linux** 确认 Git、Python 3、Bash 和 crontab 已安装，SSH Agent 或凭据管理器已可用。优先粘贴 Mac 设置中为这个仓库生成的命令。命令会用应用内的 SHA-256 校验采集器，并拒绝重定向。校验失败时，先核实版本，保留原有安装。

若使用源码安装，从已核验的 Tokei 发布源码根目录执行下面的命令。替换仓库地址，给每台设备分配唯一名称。安装器默认每 30 分钟执行一次，并尝试首次同步。需要手动控制首次运行时加 `--no-initial-sync`。

```bash
bash install.sh --repo git@github.com:OWNER/PRIVATE-REPO.git --name my-server
```

### 4. 验证和维护

- 在 Tokei 的设备列表里核对新设备和刷新时间。Linux 可运行 `sh "$HOME/.tokei/tokei-sync.sh"` 完成一次同步。只核对本机快照文件名、提交结果和状态，不将原始快照粘贴到聊天中。
- 若同步提示收发地址、采集器摘要不一致，先检查仓库归属与安装来源，确认后再从新版本重新安装。不要绕开校验或批量暂存目录。
- 如果工作区里有额外改动，保留用户文件并查明来源。多设备共用一个仓库时，不能删除其他设备的提交。
- 停用 Linux 同步时用 `crontab -e` 只移除 Tokei 的任务，保留本机账本和其他定时任务。

## 交互策略

- 每一步执行前先告诉用户要做什么，得到确认后再执行
- 已完成的步骤直接跳过并显示 ✅
- 首先判断场景：首台设备 vs 加入已有仓库
- 判断平台：Mac(跳过 crontab) vs Linux(需要 crontab)
- 出错时给出具体的修复建议

## 回答风格

简洁直接，每步一行结果。不要长段解释。像 CLI 安装向导一样。
