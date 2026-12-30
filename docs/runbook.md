# demiurge-hv 運用ランブック（microVM 構成）

## 構成概要

- ホスト: `demiurge-hv` / `192.168.0.200/24` (br0)、時間帯 Asia/Tokyo
- 構成リポジトリ: `https://github.com/sashisashi569/demiurge-host.git`（既定ブランチ `master`、ホスト作業ツリーは `/var/lib/nixos-config`）
- NixOS 構成名: `.#demiurge-hv`（nixpkgs は `nixos-26.11`）
- ゲスト: `microvm@nextcloud` / `microvm@immich` / `microvm@open-webui` / `microvm@open-terminal`
- ゲストネットワーク:
  - 共通 NAT 網: `vmbr0` (`10.77.0.1/24`, systemd-networkd DHCP + NAT)。TAP は `vm-nextcloud` / `vm-immich` / `vm-open-webui` / `vm-term`。
  - WebUI–Terminal 専用網: `vmint0`（ホスト IP・DHCP・NAT なしの L2 ブリッジ）。TAP は `int-webui` / `int-term`。Open WebUI VM は `10.78.0.1/30`、Open Terminal VM は `10.78.0.2/30`。
- 状態データ: `appdata/microvms` → `/var/lib/microvms`（各ゲストの `/var/lib` と Open Terminal の `/nix/.rw-store` ボリューム）
- 共有データ: `storage/nextcloud`・`storage/immich`・`storage/open-webui`（virtiofs 共有）。ZFS は `xattr=sa` / `acltype=posixacl`。
  - `storage/open-webui/workspace` は名前を維持しつつ **Open Terminal VM にのみ** `/mnt/workspace` としてマウントする。
  - 旧 nanoMuse 用の `storage/nanomuse` データセットと旧データは削除せず残している（新構成からは参照しない）。
- 公開: 各ゲストの Tailscale ノード（非 ephemeral、タグ付き）から `tailscale serve` で HTTPS 公開。**Open Terminal VM は Tailscale に参加しない。**
  - `https://nextcloud.tailf5a4e9.ts.net`
  - `https://immich.tailf5a4e9.ts.net`
  - `https://open-webui.tailf5a4e9.ts.net`

### VM 間アクセス制限（Open WebUI ↔ Open Terminal）

- 両 VM は同一の `vmbr0` にも接続するが、guest 側 nftables で `10.77.0.0/24` への直接通信を遮断する（`10.77.0.1` の DHCP/NAT ゲートウェイのみ許可）。
- ゲスト内 root は自身の nftables を消去できるため、ホスト側の bridge family nftables (`demiurge-guest-isolation`) でも `vm-nextcloud` / `vm-immich` / `vm-open-webui` / `vm-term` の TAP 間 L2 転送をすべて拒否する。
- VM 間通信は `vmint0` 上の `10.78.0.1` ↔ `10.78.0.2` のみ。Open WebUI VM からの出力は `10.78.0.2:8000/tcp` のみ許可。
- ホスト側 `demiurge-guest-isolation` は `vmint0` 上で `int-webui` → `int-term` の TCP 8000、その応答、ARP のみ許可し、それ以外のブリッジ転送を拒否する。
- Open Terminal VM の入力は `10.78.0.1` からの `TCP 8000` のみ許可し、それ以外の新規接続は拒否。Open Terminal から WebUI への新規接続も拒否（応答パケットのみ許可）。
- Open Terminal VM は Tailscale に参加せず、`100.64.0.0/10`・Tailscale IPv6 プレフィックス宛の通信も遮断する。WebUI–Terminal 通信に Tailscale は一切使わない。
- ホスト側 `demiurge-guest-input` は `vmbr0` からの新規接続を TCP 22 と DHCPv4 以外拒否し、`vmint0` からホストへの通信も拒否する。ホストのファイアウォール・NAT は nftables バックエンドで動作し、Tailscale も nftables モードを使う。
- Open Terminal API は `10.78.0.2:8000` にのみ bind する。Open WebUI の `MACHINE_CONNECTIONS` は `http://10.78.0.2:8000` を参照する。既存 DB 向けには初回起動時に接続 URL を `http://10.78.0.2:8000` へ更新する一回限りの migration がある（marker: `.split-terminal-vm-applied`）。

### Open Terminal の隔離・脱出対策

- Open Terminal の `agent` は Nix の `trusted-users` から外し、`sandbox = true`・`build-users-group = nixbld` を明示する。`agent` は `NIX_CONFIG` で sandbox や build-users-group を上書きできないため、root ビルダーによるゲスト内 root 取得を防ぐ。`agent` を `trusted-users` に戻したり sandbox を無効化したりしない。
- `/dev/kvm`、`/dev/vhost-*`、`/dev/vsock`、`/dev/net/tun`、`/dev/fuse` などは udev ルールで `root:root 0600` に制限する（`agent` から開けない）。
- 読み取り専用の virtiofs 共有 (`ro-store` / `vm-secrets`) は `modules/guest-common.nix` で `readOnly = true` とし、virtiofsd に `--readonly` を渡す。ゲスト側のマウントも `ro` を明示する。ホストの `/nix/store` は virtiofs 経由で書き換えられない。
- ゲスト側 nftables・デバイス制限・シークレットの権限はゲスト内 root 取得時の多層防御にすぎない。主境界は VM 分離、virtiofsd の read-only、ホスト側 nftables、`/run/vm-secrets/<vm>` の分離、Tailscale 不参加の維持。

## CI/CD の流れ

1. `update-flake.yml`: 月・金 11:45 JST（cron `45 2 * * 1,5`）。open な PR があればスキップし、なければ `flake.lock` を更新して署名済みコミットの PR を作成。
2. `verify.yml`: PR で `nix flake check` と host toplevel ビルド。失敗時は `build-failed` ラベルと Issue 作成。
3. `risk-gate.yml`: `flake.lock` 差分、許可 input、NixOS ブランチ、重要パッケージのバージョン変化からリスク判定。低リスクは `risk:low`、高リスクは `risk:high` を付与し、`reviewed` がなければ失敗。新しいコミットで `reviewed` を自動除去。
4. 低リスク PR は auto-merge（squash）。高リスク PR は `reviewed` ラベル付与後に手動マージ。
5. ホスト `nixos-deploy.timer`: 5 分ごと（最大 30 秒のランダム遅延あり）に `origin/master` を取得し、変更がなければ通知せず終了。変更があれば `appdata/microvms@pre-deploy-*` を取得して `nixos-rebuild switch --flake .#demiurge-hv` を実行。
6. 成功時は last-success マーカーを更新し、結果を journal に出力。カーネル/initrd が変わった場合は `reboot-required` をログ出力（自動再起動はしない）。失敗時は旧世代へ rollback し、last-failure マーカーに同じコミットの失敗時刻を記録して 30 分間は同じコミットを再試行しない（別のコミットなら即試行）。結果は `journalctl -u nixos-deploy` で確認する。

リスク判定ポリシーは `.github/upgrade-policy.yml`、判定スクリプトは `.github/scripts/classify-risk.sh`。

## 初回設定（リポジトリ／GitHub）

1. リポジトリを初期化して push する（旧 `/etc/nixos` の `.git` 履歴は持ち込まない）。
2. `gh` でログインした状態で次を実行し、ラベル・ruleset を設定する。

```bash
scripts/github-bootstrap.sh
```

3. GitHub App を作成してリポジトリへインストールする（Contents R/W、Pull requests R/W、Issues R/W）。
4. Actions secrets に `APP_CLIENT_ID` と `APP_PRIVATE_KEY` を登録する。
5. public 化前に `gitleaks` 等で秘密情報の混入を確認する。

## ホスト初期設定

```bash
sudo git clone https://github.com/sashisashi569/demiurge-host.git /var/lib/nixos-config
cd /var/lib/nixos-config
sudo nixos-rebuild switch --flake .#demiurge-hv
```

- 移行・検証中は `sudo systemctl stop nixos-deploy.timer` で自動デプロイを停止しておく。
- 再開は `sudo systemctl start nixos-deploy.timer`。
- 旧コンテナ環境（`/etc/nixos`）はカットオーバー確認まで変更・削除しない。

## シークレット（sops-nix）

- ホスト age 鍵: `/var/lib/sops-nix/key.txt`（root のみ、ホスト内保管・バックアップなし方針）。
- 公開鍵・作成ルール: `.sops.yaml`
- 暗号化ファイル:
  - `secrets/nextcloud.yaml`（Nextcloud 管理・DB パスワード）
  - `secrets/services.yaml`（Tailscale auth key、Immich DB パスワード）
  - `secrets/open-webui.yaml`（Open WebUI のシークレットキー・初期 admin パスワード・Open Terminal API キー）

編集例:

```bash
cd /var/lib/nixos-config
sudo SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt sops secrets/nextcloud.yaml
```

ホスト activation 時に復号され、`vm-secrets-prepare.service` が `sops-install-secrets.service` の後に実ファイルへ展開する。

- `/run/vm-secrets/nextcloud/{db_password,admin_password,tailscale_authkey}`
- `/run/vm-secrets/immich/{db_password,tailscale_authkey}`
- `/run/vm-secrets/open-webui/{webui-env,tailscale_authkey}`
- `/run/vm-secrets/open-terminal/open-terminal-env`（Tailscale キーは渡さない）

各ディレクトリは対象ゲストにのみ virtiofs で読み取り専用共有される。CI は暗号文のみを扱い、復号鍵を持たない。

ホスト側のシークレットや `sops.templates` の内容が変わると、`restartTriggers` により影響するゲストの `microvm@<name>.service` が `nixos-rebuild switch` 時に自動再起動され、`/run/vm-secrets` の新しい内容が反映される。

### Open Terminal API キーのローテーション

`open_terminal_api_key` は Open Terminal API 用のキーで、Tailscale や他 VM の権限は持たない。漏えいが疑われる場合や定期ローテーション時は次の手順で更新する。

1. ホスト上で新しいランダムキーを生成し、`secrets/open-webui.yaml` の `open_terminal_api_key` を sops で更新する。値は端末ログ・PR・チャットに残さない。

   ```bash
   sudo SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt sops secrets/open-webui.yaml
   ```

2. 作業ブランチを作成してコミットし、PR 経由で `master` に反映する。`modules/vm-secrets.nix` の restart trigger により、反映後の自動デプロイで `open-webui` と `open-terminal` が再起動され、`/run/vm-secrets/` の環境ファイルが更新される。
3. デプロイ後にホストで `/run/vm-secrets/open-terminal/open-terminal-env` が更新されていることを確認する（値は表示しない）。
4. Open WebUI の Admin Settings → Integrations → Open Terminal から接続確認する。旧キーが残って接続に失敗する場合は、同画面で接続 URL `http://10.78.0.2:8000` と新しい API キーを登録し直す。
5. 漏えいした旧キーは再利用しない。Open Terminal 内のシークレットはゲスト root が読める前提で、権限を最小限に保つ。

## Open WebUI / Conduit 初期設定

### 管理画面へのログイン

- URL: `https://open-webui.tailf5a4e9.ts.net`
- 初期 admin: `admin@demiurge.local`
- 初期パスワードは `secrets/open-webui.yaml` の `open_webui_admin_password`。ホスト上で確認する場合:

```bash
sudo grep '^WEBUI_ADMIN_PASSWORD=' /run/vm-secrets/open-webui/webui-env | cut -d= -f2-
```

初回ログイン後にパスワードを変更する。`WEBUI_ADMIN_EMAIL` / `WEBUI_ADMIN_PASSWORD` は初回起動時のみユーザー作成に使われる。

### モデルの接続

Open WebUI の **Admin Settings → Connections** で OpenAI 互換エンドポイントを追加する。既存の OpenCode Go を使う場合は Base URL に `https://opencode.ai/zen/go/v1`、API Key とモデル ID を設定する（秘密情報はこのリポジトリに書かない）。

### モデルの公開範囲

`BYPASS_MODEL_ACCESS_CONTROL=True` を設定しており、接続済みプロバイダーのモデルとワークスペースモデルを、**サインイン済みの全ユーザーが利用できる**ようにしている。個別モデルごとのアクセス制御は行わない。

- ユーザー作成は Admin Panel → Users から行う。
- 特定モデルだけ制限したい場合はこの設定を外し、モデル/接続の Access Control を設定する。
- 新規サインアップを許可する場合は `ENABLE_SIGNUP` と `DEFAULT_USER_ROLE` も見直す。

### Web検索

デフォルトで **DuckDuckGo** を使う Web 検索を有効化している。`ENABLE_WEB_SEARCH=True`、`WEB_SEARCH_ENGINE=duckduckgo`、`BYPASS_WEB_SEARCH_EMBEDDING_AND_RETRIEVAL=True` を設定し、既存 DB の `web.search.*` 設定も初回起動時に一度だけ更新する。

- チャットの Web検索ボタン、またはモデルの builtin `web_search` ツールから利用する。
- 新規チャットではモデルのデフォルト機能として `web_search` を有効化している。既存チャットでモデルに `search_web` が見えない場合は、入力欄の Web Search トグルを ON にするか、**Settings → Interface → Web Search in Chat** を **Always** にする。モデル側の Capability/Builtin tools で Web Search が無効になっていないかも確認する。
- 検索エンジンを変える場合は **Admin Settings → Web Search** で設定する（Brave/Tavily/SearXNG などは API キーや URL が必要）。
- DuckDuckGo がレート制限やブロックに遭う場合は、SearXNG を別途立てて `SEARXNG_QUERY_URL` を設定するか、API キー付きの検索プロバイダーへ切り替える。
- `BYPASS_WEB_SEARCH_EMBEDDING_AND_RETRIEVAL=True` は、この構成で埋め込みモデルを無効化しているため必須。

### Open Terminal（VM 上のシェル・Nix・ブラウザ）

- Open Terminal は **別 VM `open-terminal`** の `10.78.0.2:8000` で起動し、Open WebUI の `MACHINE_CONNECTIONS` に `http://10.78.0.2:8000` として登録される。接続の `config.access_grants` は全ユーザー read にしている。
- Open WebUI の Open Terminal 接続は `config.open_webui_access` を `false` にしている。Open WebUI は Open Terminal へのトンネルを開かず、コマンドに `OPEN_WEBUI_TOKEN` を渡さない。既存 DB 向けには初回起動時に `open_webui_access` を `false` へ更新する一回限りの migration がある（marker: `.terminal-owui-access-disabled-applied`）。Admin Settings の Advanced から再有効化しない。
- Open Terminal VM は Tailscale に参加せず、`vmint0` 専用リンク経由でのみ Open WebUI VM と通信する（詳細は「VM 間アクセス制限」参照）。
- モデルのデフォルト metadata に `machineId: "open-terminal"` と `capabilities.terminal: true` を設定しており、**新規チャットでは VM Open Terminal が既定選択**になる。既存チャットは入力欄の Machine メニュー（クラウドアイコン）から **VM Open Terminal** を選ぶ。
- 作業ディレクトリは Open Terminal VM の `/mnt/workspace`（ホスト `storage/open-webui/workspace` を virtiofs 共有）。
- シェルは Open Terminal VM の `agent` ユーザー（uid 1000）で動き、Nix flakes と `chromium` が使える。Open WebUI VM には workspace シェア、Nix 書き込みオーバーレイ、Chromium、Open Terminal を置かない。
- ブラウザは managed Chromium の headless モード。ログイン状態は `/mnt/workspace/.local/state/open-terminal/browser/` に保存される。Open WebUI の Browser タブ経由でログイン・操作する。
- Open Terminal は `nixpkgs-unstable` 入力のパッケージに追従する（`flake.lock` の `nixpkgs-unstable` を更新すると Open Terminal も更新される）。ただし 2026-12-28 時点の `nixos-unstable` は 0.19.1 のため、0.19.3 が入るまでは `vms/open-terminal.nix` でローカルに v0.19.3 を固定している。unstable が 0.19.3 以上になったら override を外す。
- 0.19.3 の `manage_browser` ツールではアシスタントが Browser タブを自分で開ける。それ以前の版ではユーザーが事前に + → Browser で開く必要がある。
- Nix のラッパーは `open-terminal` 実行時のみ依存パッケージを `sys.path` に追加するため、Chrome 起動用の `python -c` シムが `open_terminal` を import できず失敗する。`pkgs/open-terminal-pythonpath.patch` で親プロセスの `sys.path` をシムへ引き継いで回避している。Open Terminal 更新時に不要になったか確認する。
- 起動後に接続が表示されない場合は、Admin Settings → Integrations → Open Terminal で URL `http://10.78.0.2:8000` と `OPEN_TERMINAL_API_KEY` を手動登録する。API キーはホストの `/run/vm-secrets/open-terminal/open-terminal-env` にある（Open Terminal VM 内では `/run/vm-secrets/open-terminal-env`）。

### Conduit（Android クライアント・push 通知）

1. Android に Conduit をインストールする。
2. サーバーに `https://open-webui.tailf5a4e9.ts.net` を追加し、admin アカウントでログインする。
3. Conduit の **Push Notifications** を有効にする。admin の場合は Open WebUI に Conduit Push function を自動インストールできる。手動の場合は Admin Panel → Functions で `https://raw.githubusercontent.com/cogwheel0/conduit/main/server-plugins/openwebui/conduit_push.py` をインポートし、Function ID を `conduit_push` にする。
4. Google サービスを避ける場合は Conduit の UnifiedPush 配信元を選ぶ。Open WebUI 側の function 設定で配信元ホストを許可する。
5. 通知経路を他の VM イベントと束ねるかは別途検討する。現時点では Conduit は Open WebUI の会話・定期タスク通知用。

## 手動デプロイ・ロールバック

```bash
sudo systemctl start nixos-deploy.service
journalctl -u nixos-deploy -n 100 --no-pager
cat /var/lib/nixos-deploy/last-success
```

ロールバック:

```bash
sudo nixos-rebuild switch --rollback
# または該当 PR を revert して master にマージし、次回デプロイを待つ
sudo systemctl stop nixos-deploy.timer   # 自動化停止
```

ゲスト・データのロールバック:

```bash
sudo systemctl stop microvm@<name>.service
sudo zfs list -t snapshot -r appdata/microvms
sudo zfs rollback appdata/microvms@pre-deploy-<timestamp>
```

旧コンテナ再開（カットオーバー後 2 週間の監査期間中）:

```bash
# 旧 NixOS 世代または /etc/nixos の構成で旧コンテナを起動する
sudo nixos-rebuild switch --rollback
```

## ゲスト状態確認

```bash
systemctl status microvm@nextcloud microvm@immich microvm@open-webui microvm@open-terminal
systemctl status microvm-virtiofsd@nextcloud microvm-virtiofsd@immich microvm-virtiofsd@open-webui microvm-virtiofsd@open-terminal
journalctl -u microvm@nextcloud -n 100 --no-pager
sudo virsh --connect qemu:///system list  # 必要時
```

ゲストへはホストから `microvm` コマンドやシリアルログで確認する。各ゲストのサービス確認例:

- Nextcloud: `curl -sI http://127.0.0.1`（ゲスト内）、Tailscale 経由で `https://nextcloud.tailf5a4e9.ts.net`
- Immich: `curl -sI http://127.0.0.1:2283`
- Open WebUI: Open WebUI VM 内で `systemctl status open-webui`、`curl -sI http://127.0.0.1:8080`、Tailscale 経由で `https://open-webui.tailf5a4e9.ts.net`
- Open Terminal / Nix: Open Terminal VM 内で `systemctl status open-terminal`、`curl -s http://10.78.0.2:8000/health`、`runuser -u agent -- nix shell nixpkgs#hello -c hello`（作業ディレクトリは `/mnt/workspace`）
- Open Terminal の隔離確認: Open Terminal VM 内で `ls -l /dev/kvm /dev/vhost-* /dev/vsock /dev/net/tun /dev/fuse` が `root root 0600`、`findmnt -no OPTIONS /nix/.ro-store /run/vm-secrets` が `ro` を含むこと、`nix config show | grep -E '^(sandbox|build-users-group|trusted-users)'` が `true` / `nixbld` / `root` であることを確認する。レポートと同じ `NIX_CONFIG` 上書き（`sandbox = false` / `build-users-group=`）を試しても root ビルダーが起動しないこと。
- ホスト側の隔離確認: ホストで `sudo nft list table bridge demiurge-guest-isolation` / `sudo nft list table inet demiurge-guest-input` が表示され、`/var/lib/microvms/open-terminal/current/bin/virtiofsd-run` に `ro-store` と `vm-secrets` の `--readonly` が含まれること。
- VM 間アクセス確認: Open WebUI VM 内で `curl -s http://10.78.0.2:8000/health` が成功し、Open Terminal VM から `curl -m 2 http://10.78.0.1:8080` / `curl -m 2 http://10.77.0.x:...` が失敗すること。ゲスト内 root で nftables を消去しても、ホスト側ルールにより他ゲストへの到達とホストの TCP 22 以外への到達が拒否されること。`systemctl is-enabled tailscale` は Open Terminal VM で無効。

## 再起動が必要な更新

`nixos-deploy` は `/run/current-system/kernel` と `/run/booted-system/kernel`（および initrd）を比較し、差分があれば `reboot-required` を journal に出力する。自動再起動は行わない。`journalctl -u nixos-deploy` で確認し、メンテナンス窓で `sudo systemctl reboot` を実行し、再起動後に 4 ゲストの自動起動を確認する。

## 障害時チェック

```bash
zpool status -x
zfs list -o name,used,avail,mountpoint
findmnt /var/lib/microvms /srv/storage/nextcloud /srv/storage/immich /srv/storage/open-webui
systemctl --failed
journalctl -u sops-install-secrets -n 100 --no-pager
journalctl -u vm-secrets-prepare -n 100 --no-pager
journalctl -u nixos-deploy -n 100 --no-pager
```

## Tailscale タグと ACL

Tailscale を使うのは `nextcloud` / `immich` / `open-webui` の 3 ゲストのみ。`open-terminal` は Tailscale に参加させず、auth key も渡さない。VM 間通信 (`10.78.0.0/30`) はホスト専用ブリッジ `vmint0` で行い、Tailscale 経路は使わない。

ゲストは既存の reusable auth key（`secrets/services.yaml` の `tailscale_authkey`）を使いつつ、`tailscale up --advertise-tags=tag:https` でタグを要求する。ACL の都合上、タグはサービス別ではなく通信プロトコル単位で定義しているため、Tailscale ゲストは `tag:https`を持つ。役割別のタグ分離が必要になった場合は、ACL の `tagOwners` と auth key の運用を
見直す。

旧サイドカー（`demiurge-nextcloud` 等）のデバイスが残っていると最終名
（`nextcloud` 等）と衝突するため、カットオーバー時に旧デバイスを削除してから
ゲストを登録し直す。移行中に一時名を使う場合は各 `vms/*.nix` の
`networking.hostName` を変更する。
