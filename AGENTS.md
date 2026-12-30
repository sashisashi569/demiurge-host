# AGENTS.md

このリポジトリは、単一の NixOS ホスト `demiurge-hv` と 4 台の microVM
（`nextcloud` / `immich` / `open-webui` / `open-terminal`）を宣言的に管理する
構成リポジトリである。作業時はこのファイルの制約に従い、詳細な運用手順は
`docs/runbook.md`、設計・移行の背景は `docs/phase0.md` を参照する。

## 前提

- NixOS 構成名は `.#demiurge-hv`。ゲストは `vms/*.nix`、ホストは
  `hosts/demiurge-hv/`、共通モジュールは `modules/` にある。
- 本番ホスト上の作業ツリーは `/var/lib/nixos-config`、リモートは
  `https://github.com/sashisashi569/demiurge-host.git`（既定ブランチ `master`）。
- `master` へのマージは本番へ反映され得る。ホストの `nixos-deploy.timer` が
  5 分ごとに `origin/master` を取得し、変更があれば
  `appdata/microvms@pre-deploy-*` スナップショットを取得して
  `nixos-rebuild switch --flake .#demiurge-hv` を実行する。失敗時は旧世代へ
  rollback され、同じコミットは 30 分のクールダウン後に再試行される。自動
  再起動は行われない。
- 本番ホストの `/var/lib/nixos-config` は deploy 時に `origin/master` へ
  `git reset --hard` される。恒久的な変更は必ずコミットし、PR 経由で
  `master` に反映する。ホスト上で直接編集しただけで終わらせない。
- README・docs・コメントは日本語で記述し、既存の表記に合わせる。

## 変更後の検証

NixOS 構成やゲスト構成を変更したら、少なくとも次を実行して成功を確認する。

```bash
export NIX_CONFIG="experimental-features = nix-command flakes"
nix flake check --print-build-logs
nix build .#nixosConfigurations.demiurge-hv.config.system.build.toplevel --no-link --print-build-logs
```

- CI の `verify` はこの 2 コマンドと同じ検証を行う。失敗すると PR に
  `build-failed` ラベルが付き、マージがブロックされる。
- `.github/upgrade-policy.yml` や `.github/scripts/classify-risk.sh` を変更した
  場合は、base/head を指定して `classify-risk.sh` を実行し、想定どおりの
  `risk:low` / `risk:high` になることを確認する。
- 実機で確認する場合も、まず build や状態確認など読み取り専用の操作に留める。

## Git・CI・デプロイのルール

- `master` は保護されている。直接 push・force push・削除は禁止。変更は必ず
  PR 経由で行い、squash merge のみ、linear history、署名済みコミットが必須。
  必須チェックは `verify` と `risk-gate`。
- 特段の指定がない限り、編集は最新の `master`（`origin/master`）から作成した
  作業ブランチで行い、そのブランチから PR を作成する。`master` 上で直接編集しない。
- 最近のコミットに合わせ、コミットメッセージは
  `fix(deploy): ...` のような Conventional Commits 形式を基本とする。
- `risk-gate` の判定:
  - `flake.lock` 以外の変更を含む PR、未知・機密 input の変更、許可外の
    `nixpkgs-unstable` 参照、重要なパッケージの条件付きバージョン変化は
    `risk:high`。高リスク PR は人間が `reviewed` ラベルを付けるまでマージ不可。
    新しいコミットが push されると `reviewed` は自動で外れる。
  - 許可 input は `nixpkgs`（`NixOS/nixpkgs` の `nixos-26.11`）と
    `nixpkgs-unstable`（`nixos-unstable`）。`microvm` と `sops-nix` は機密 input。
  - `nixpkgs-unstable` を参照してよい Nix ファイルは `flake.nix`、
    `vms/open-terminal.nix`、`modules/microvm-host.nix` のみ。追加・変更時は
    `.github/upgrade-policy.yml` を正とする。
  - 低リスク PR は auto-merge（squash）される。`flake.lock` はスケジュール
    ワークフローが更新するため、手動で書き換えず、依存更新には
    `nix flake update` を使って PR を作る。
- すべての PR は auto-merge を有効にして作成して構わない。PR の自動チェック
  （`verify`・`risk-gate` などの必須チェックとルールセット）に信頼を移譲する。
  高リスク PR は `reviewed` ラベルが付与され必須チェックが通るまでマージされない。
- 本番ホストの手動デプロイ・rollback・自動化停止は、ユーザーから明示的に
  依頼された場合のみ行う。手順は `docs/runbook.md` に従う。
- カーネル/initrd 更新時は再起動が必要になるが、自動再起動はしない。
  `journalctl -u nixos-deploy` で `reboot-required` を確認し、再起動は
  メンテナンス窓でユーザーの指示により実行する。

## シークレット

- 平文の秘密情報（パスワード、API キー、トークン、秘密鍵など）を
  リポジトリ・ドキュメント・設定・コミット・PR 本文・ログへ書かない。
  例示にはプレースホルダを使う。
- シークレットは `secrets/*.yaml` に sops で暗号化して管理する
  （ルールは `.sops.yaml`）。CI は暗号文のみを扱い、復号鍵を持たない。
- 編集はホストの root と age 鍵 `/var/lib/sops-nix/key.txt` が必要。

  ```bash
  sudo SOPS_AGE_KEY_FILE=/var/lib/sops-nix/key.txt sops secrets/<name>.yaml
  ```

  明示的な依頼がない限り復号内容を表示・共有しない。
- activation 時に復号された値は `/run/vm-secrets/<vm>/` へ実ファイルとして
  展開され、各ゲストへ read-only で共有される。共有範囲を広げたり、対象外の
  ゲストへ渡したりしない。`open-terminal` には Tailscale の auth key を渡さない。

## 構成上の不変条件

### ネットワークとゲスト分離

- ホストは `br0`（`192.168.0.200/24`）、ゲスト共通 NAT 網は `vmbr0`
  （`10.77.0.1/24`）、Open WebUI–Open Terminal 専用の L2 ブリッジが `vmint0`
  （IP・DHCP・NAT なし）。WebUI は `10.78.0.1`、Terminal は `10.78.0.2`。
- Open Terminal API は `10.78.0.2:8000` にのみ bind し、
  `http://10.78.0.1` からの TCP 8000 のみ許可する。ゲスト側 nftables の分離
  ルールを緩めたり、`vmbr0` やホストへ API を公開したりしない。
- Open Terminal VM は Tailscale に参加させない。Tailscale を使うのは
  `nextcloud` / `immich` / `open-webui` の 3 台のみで、`tag:https` と
  `tailscale serve` で HTTPS 公開する。WebUI–Terminal 間に Tailscale は使わない。
- Open WebUI の `MACHINE_CONNECTIONS` の接続先は `http://10.78.0.2:8000` を
  維持する（既存 DB 向けの一回限りの migration がある）。
- Open WebUI の Open Terminal 接続では `config.open_webui_access = false` を維持し、
  Open Terminal のコマンドへ `OPEN_WEBUI_TOKEN` を渡すトンネルを開かない。既存 DB
  向けの migration（marker: `.terminal-owui-access-disabled-applied`）があり、
  Admin Settings から再び有効化しない。
- ゲスト内 root は自身の nftables を消去できるため、ホスト側の nftables
  (`demiurge-guest-input` / `demiurge-guest-isolation`) によるゲスト→ホスト・
  ゲスト間の遮断を維持する。ホスト側のファイアウォール/NAT は nftables
  バックエンドで動作し、Tailscale も nftables モードを強制する。

### ストレージとバックアップ

- ゲスト状態は `appdata/microvms` → `/var/lib/microvms`。共有データは
  `storage/nextcloud`・`storage/immich`・`storage/open-webui` を virtiofs 共有する。
- `storage/open-webui/workspace` は名前を維持し、Open Terminal VM にのみ
  `/mnt/workspace` としてマウントする。Open WebUI VM 側へマウントしない。
- 旧 nanoMuse 用の `storage/nanomuse` は参照しないがデータは残す。既存の
  sanoid/syncoid バックアップや ZFS スナップショットを削除・破壊しない。
- deploy の `appdata/microvms@pre-deploy-*` スナップショットは自動でローテート
  される。手動で削除・rollback しない。旧 `/etc/nixos` や旧コンテナ、旧データも
  指示なく変更・削除しない。

### Open Terminal

- `nixpkgs-unstable` を参照するのは上記の許可ファイルのみ。Open Terminal は
  この入力を追従する。
- 現状は `vms/open-terminal.nix` で v0.19.3 をローカル固定している。
  `nixos-unstable` が 0.19.3 以上になったら override を外し、動作を確認する。
- `pkgs/open-terminal-pythonpath.patch` は Chrome 起動シムへ `sys.path` を
  引き継ぐための回避策。Open Terminal 更新時に不要になったか確認する。
- 実行ユーザーは `agent`（uid 1000）、作業ディレクトリは
  `/mnt/workspace`。ブラウザ状態は workspace 配下に保存される。
- `agent` は Nix の `trusted-users` に含めない。`sandbox = true`、
  `build-users-group = "nixbld"`、`allowed-users = [ "root" "agent" ]` を維持し、
  `agent` から sandbox や build-users-group を上書きさせない。
- `/dev/kvm`、`/dev/vhost-*`、`/dev/vsock`、`/dev/net/tun`、`/dev/fuse` は
  `root:root 0600` に制限する。読み取り専用 virtiofs 共有 (`ro-store` /
  `vm-secrets`) は `readOnly = true` とゲスト側 `ro` マウントを維持する。

## 参照

- `README.md`: 構成概要と主要ファイル
- `docs/runbook.md`: 運用手順・初期設定・障害時チェック・ロールバック
- `docs/phase0.md`: 実機調査に基づく設計判定と移行時の注意
- `.github/upgrade-policy.yml` / `.github/scripts/classify-risk.sh`: リスク判定
- `flake.nix`: ホスト・ゲストの構成定義と検証対象
