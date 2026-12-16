# 编译出包 / Build and package MinIO Console

本目录和相关脚本用于从源码编译 MinIO Console，产出多平台二进制和 Linux 安装包
（deb/rpm/apk），命名和布局与 lcell/minio 的打包保持一致。

These scripts build MinIO Console from source and produce multi-platform binaries
and Linux packages (deb/rpm/apk), following the same naming and layout as the
packaging in lcell/minio.

## 前端 / Frontend

前端静态文件已提交在 `web-app/build/`，由 `web-app/assets.go` 通过 `//go:embed build/*`
嵌入二进制，因此默认构建不需要 Node.js 或 yarn。如需重新构建前端，设置
`REBUILD_FRONTEND=1`（需要 yarn）。

The frontend is committed in `web-app/build/` and embedded by `web-app/assets.go`,
so the default build needs neither Node.js nor yarn. Set `REBUILD_FRONTEND=1`
(requires yarn) to rebuild it first.

## 产物 / Artifacts

输出目录 `dist/`（可用 `DIST_DIR` 环境变量修改）：

| 类型 | 文件名 |
| --- | --- |
| Linux 二进制 | `console.linux-amd64.<LABEL>`、`console.linux-arm64.<LABEL>`、`console.linux-ppc64le.<LABEL>` |
| macOS 二进制 | `console.darwin-amd64.<LABEL>`、`console.darwin-arm64.<LABEL>` |
| Windows 二进制 | `console.windows-amd64.<LABEL>.exe` |
| deb | `console_<版本>_amd64.deb`、`console_<版本>_arm64.deb`、`console_<版本>_ppc64el.deb` |
| rpm | `console-<版本>-1.x86_64.rpm`、`console-<版本>-1.aarch64.rpm`、`console-<版本>-1.ppc64le.rpm` |
| apk | `console_<版本>_x86_64.apk`、`console_<版本>_aarch64.apk`、`console_<版本>_ppc64le.apk` |
| 校验和 | 每个文件对应一个 `<文件名>.sha256sum`，另有汇总 `sha256sums.txt` |

- `<LABEL>`：HEAD 正好位于 `RELEASE.<时间戳>` 形式的 tag 上时为该 tag；否则为
  `DEVELOPMENT.<提交时间 UTC>`。标签会写入二进制，`console --version` 可查看。
- `<版本>`：标签中的时间戳去掉分隔符再加 `.0.0`，例如 `DEVELOPMENT.2024-10-09T22-08-48Z`
  对应 `20241009220848.0.0`。
- deb/rpm/apk 内容：`/usr/local/bin/console` 和 `/lib/systemd/system/console.service`
  （服务文件来自 `systemd/console.service`）。安装包不会创建 `console-user` 用户和
  `/etc/default/minio-console`，需要按 `systemd/README.md` 自行准备。

## 本地构建 / Local build

需要 Go（版本见 `go.mod`）、git、bash 和 [nFPM](https://nfpm.goreleaser.com)：

```sh
NFPM_VERSION=2.49.2
curl -sSfL -o /tmp/nfpm.tar.gz \
  "https://github.com/goreleaser/nfpm/releases/download/v${NFPM_VERSION}/nfpm_${NFPM_VERSION}_Linux_x86_64.tar.gz"
sudo tar -xzf /tmp/nfpm.tar.gz -C /usr/local/bin nfpm

make package            # 或 bash buildscripts/package.sh
ls dist/
```

可选环境变量：`TARGETS`（如 `TARGETS="linux/amd64 linux/arm64"`）、`PKG_FORMATS`
（默认 `deb rpm apk`，设为空则只编译二进制）、`DIST_DIR`、`RELEASE_LABEL`、
`PKG_VERSION`、`REBUILD_FRONTEND`、`NFPM`。

## GitHub Actions

工作流 `.github/workflows/package.yml`（名称 **Build packages**）：

1. **手动触发**：仓库页面 → Actions → Build packages → Run workflow，可选择分支，
   并可修改 `targets`。注意：`workflow_dispatch` 只有在该工作流文件进入默认分支
   （master）后才会出现在页面上。
2. **推送 tag 触发**：`git tag RELEASE.<时间戳> && git push origin RELEASE.<时间戳>`。

产物位置：

- 两种触发方式都会把 `dist/` 上传为该次运行的 artifact，名称为
  `console-packages-<分支或 tag 名>`，在运行页面底部 Artifacts 下载。
- 由 tag 触发时，还会把全部产物附加到本仓库中该 tag 对应的 GitHub Release；
  如果 Release 不存在会自动创建。
