# 3X-UI + VLESS REALITY + Vision 一键安装

在 Linux VPS 上自动安装 3X-UI，创建一个默认使用 XTLS Vision 的 VLESS REALITY 节点，并生成面板登录信息、单节点链接、原始订阅和 Clash 订阅。使用服务器的公网 IPv4 即可部署。[3X-UI 上游项目](https://github.com/Mhsanaei/3x-ui)

## 快速安装

- 准备一台使用 `systemd`、尚未安装 3X-UI 的 Linux VPS，架构为 `x86_64` 或 `aarch64`。
- 支持 Ubuntu 22.04+、Debian 12+、CentOS / RHEL / Rocky Linux / AlmaLinux 9+。
- VPS 需要有 `curl`，并能访问 GitHub 和系统软件源。安装使用 root 权限。用普通用户登录时，先执行 `sudo -i`，再在 Bash 中运行下面的命令。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/syklabs/3xui-vless-reality-vision/main/3xvrv.sh) --sub-https
```

首次安装时，按客户端支持的方式选择订阅协议。

| 安装参数 | 订阅方式 |
| --- | --- |
| `--sub-https` | 使用自签名 HTTPS。客户端需要信任服务器上的证书 `/etc/x-ui/cert/cert.crt`。 |
| `--sub-http` | 使用 HTTP。下载订阅时，订阅地址和节点凭据以明文传输。 |

使用 HTTP 订阅时，将安装命令中的 `--sub-https` 换成 `--sub-http`。这两个参数控制原始订阅和 Clash 订阅的下载协议。管理面板使用自签名 HTTPS，节点连接使用 VLESS REALITY 加密。

如果已经下载或克隆整个仓库，也可以在项目目录执行 `sudo bash ./3xvrv.sh --sub-https`。

### 默认端口

面板、节点和订阅分别使用不同的 TCP 端口，安装前确保所选端口空闲。使用云安全组时，按用途放行对应的入站端口。

| 端口 | 配置项 | 用途 |
| --- | --- | --- |
| `15080/tcp` | `PANEL_PORT` | 浏览器访问 3X-UI 管理面板 |
| `8443/tcp` | `VLESS_PORT` | 客户端连接 VLESS REALITY 节点 |
| `2083/tcp` | `SUB_PORT` | 客户端下载原始订阅或 Clash 订阅 |

脚本会为已安装的 UFW 添加规则，或在 firewalld 运行时添加规则。UFW 规则在服务启用后生效。

## 登录面板与连接节点

安装完成后，脚本将连接信息输出到终端，并保存到 root 的家目录，文件名为 `vless_<公网IPv4>.txt`，例如 `/root/vless_203.0.113.10.txt`。文件权限为 `600`，其中包含面板密码、API Token、订阅地址和 REALITY 私钥，请妥善保管。

1. **登录面板**。打开安装输出中的完整面板地址，包括端口和随机路径，再使用提供的用户名和密码登录。由于面板使用自签名证书，浏览器可能提示证书未受信任。
2. **导入节点**。在支持 VLESS、REALITY 和 XTLS Vision 的客户端中导入 `vless://` 节点链接。需要通过订阅更新节点时，按客户端支持的格式添加「原始订阅」或「Clash 订阅」。

## 自定义配置

首次安装前，可以下载并修改默认配置，再用 `--config 文件` 指定本地路径。相对路径以执行命令时的目录为准。例如 `443/tcp` 空闲时，可设置 `VLESS_PORT=443`。[3xvrv.conf](3xvrv.conf)

```bash
curl -fsSLO https://raw.githubusercontent.com/syklabs/3xui-vless-reality-vision/main/3xvrv.conf
# 修改 3xvrv.conf 后再安装
bash <(curl -fsSL https://raw.githubusercontent.com/syklabs/3xui-vless-reality-vision/main/3xvrv.sh) --sub-https \
  --config ./3xvrv.conf
```

配置采用 `KEY=VALUE` 格式，支持以 `#` 开头的整行注释。直接填写值，含空格的节点名也无需加引号。除上面的三个端口外，还可以配置以下参数。

| 配置项 | 默认值 | 用途 |
| --- | --- | --- |
| `PANEL_VERSION` | `v3.11.0` | 安装的 3X-UI 版本标签 |
| `PANEL_USER` | `syk` | 管理面板用户名 |
| `VLESS_SNI` | `addons.mozilla.org` | REALITY 使用的 SNI，目标地址为该域名的 `443` 端口 |
| `VLESS_FLOW` | `xtls-rprx-vision` | VLESS 流控模式 |
| `VLESS_NETWORK` | `tcp` | 节点传输方式，需与节点模板中的传输设置兼容 |
| `VLESS_FINGERPRINT` | `chrome` | REALITY 客户端指纹 |
| `NODE_NAME` | 留空 | 节点名称。留空时根据探测到的国家码和随机后缀生成 |

`PANEL_PORT`、`SUB_PORT`、`VLESS_PORT` 和 `NODE_NAME` 也可以通过非空的同名环境变量覆盖。公网 IPv4 默认自动探测，探测失败时可在同一个 Bash 会话中先执行 `export SERVER_IP=203.0.113.10`，将示例地址换成自己的公网 IPv4，再运行安装命令。

本地执行时，脚本优先读取脚本同目录下的 `3xvrv.conf` 和 `ref/node.json`，缺少的文件从本仓库的 GitHub `main` 分支下载。通过 `bash <(curl ...)` 执行时，默认从 GitHub 获取这两个文件。指定 `--config` 后，配置从指定的本地文件读取，节点模板仍按上述规则获取。

节点模板中的 `@@变量名@@` 会在安装时替换成配置值和生成的节点参数。需要定制入站配置时，修改本地脚本同目录下的模板，然后执行本地脚本。[ref/node.json](ref/node.json)

## 常见问题

- **脚本提示已安装 3X-UI**。安装流程会停止。可以继续在现有面板中管理节点。需要全新安装时，先备份配置，再按下方步骤卸载。
- **面板、订阅或节点无法从外部访问**。检查云安全组和本机防火墙是否放行了对应端口，并核对客户端使用的公网 IPv4。面板需使用安装输出中的完整地址。
- **安装时服务启动失败**。运行 `systemctl status x-ui --no-pager` 查看服务状态，运行 `journalctl -u x-ui -n 50 --no-pager` 查看近期日志。
- **查看脚本帮助**。在线调用脚本时，只传 `--help` 或 `-h` 即可查看支持的参数。

## 卸载

确认后，卸载会移除 3X-UI 服务、所有节点、证书和数据库，并尝试清理本机防火墙规则。请先备份 `/etc/x-ui`，然后在 root Bash 中运行以下命令，按提示输入 `y` 或 `yes` 确认。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/syklabs/3xui-vless-reality-vision/main/3xvrv.sh) --uninstall
```

## 许可证

本项目采用 MIT 许可证。[LICENSE](LICENSE)
