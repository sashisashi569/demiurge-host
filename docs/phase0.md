# Phase 0 調査・設計メモ（実機値）

- 実施日: 2026-12-27
- ホスト: `demiurge-hv`（x86_64-linux、Intel CPU、KVM は `kvm-intel`）
- プール: `appdata`（SSD x2 mirror、既存）、`storage`（HDD x5 raidz1、既存）
- ネットワーク: `br0` = `192.168.0.200/24`、`eno1` 収容。ゲスト用 `vmbr0` = `10.77.0.1/24` + NAT。WebUI–Terminal 用のホスト専用 L2 `vmint0`（IP/DHCP/NAT なし）を追加し、`10.78.0.0/30` で接続する。
- Tailnet: `tailf5a4e9.ts.net`。最終ノード名は `nextcloud` / `immich` / `open-webui`（旧 `demiurge-*` サイドカーはカットオーバー時に削除してから使用）。旧 nanoMuse の `nanomuse-relay` / `nanomuse-runtime` は 2026-12-28 に Open WebUI 構成へ置き換え、同日 Open WebUI と Open Terminal を別 microVM に分離した（Open Terminal は Tailscale 不参加）。

## G1〜G10 判定

| # | 項目 | 判定 |
|---|---|---|
| G1 | 現行バージョンと nixpkgs の対応 | Nextcloud はコンテナ `35.0.4`、新構成も `pkgs.nextcloud35` の `35.0.4`。Immich はコンテナ `v3.3.6`、nixpkgs 26.11 は `3.4.3`（アップグレード前提）。PostgreSQL は新旧ともメジャー17→18のダンプ復元をPhase 5で実施。 |
| G2 | Immich の実装方式 | NixOS `services.immich`（`pkgs.immich` 3.4.3、ローカル PostgreSQL + pgvector/vectorchord、Redis、ML）を採用。OCI 不要。 |
| G3 | GPU／ハードウェアトランスコード | ホストに GPU なし。Immich は CPU エンコード/ML 設定（`accelerationDevices = []`）で運用。 |
| G4 | ゲストごとの nixpkgs | 基本は全ゲスト `nixos-26.11`。Open Terminal のみ `nixpkgs-unstable` 入力を参照する（現状は 0.19.3 をローカル固定）。 |
| G5 | データ量と停止許容時間 | 現時点: Immich 約 3.3 GiB、Nextcloud は初期状態、Open WebUI は小容量。事前 rsync 後に短時間の最終同期でカットオーバー可能。 |
| G6 | リソース配分 | host 31 GiB / 4 threads。ゲスト: nextcloud 3 GiB/2vcpu、immich 6 GiB/2vcpu、open-webui 4 GiB/2vcpu、open-terminal 4 GiB/2vcpu。ZFS ARC 上限 8 GiB。合計 17 GiB + ARC で余裕を確保。 |
| G7 | Tailscale 設計 | ACL の都合上、タグはプロトコル単位。Tailscale を使う 3 ゲスト（nextcloud / immich / open-webui）を `tag:https` とする。Open Terminal は Tailscale 不参加。各ゲスト非 ephemeral。MagicDNS 名はゲスト名。旧サイドカー削除後に最終名で再登録する。 |
| G8 | 秘密情報インベントリ | `secrets/{host,nextcloud,services,open-webui}.yaml` に集約。ホスト activation で復号し `/run/vm-secrets/<vm>/` に実ファイル展開。CI は暗号文のみ。 |
| G9 | 再起動ポリシー | 自動再起動なし。deploy 成功時に `phase=reboot-required` を ntfy 通知し、手動メンテナンス窓で再起動。 |
| G10 | バックアップ先 | 既存 `sanoid` + `syncoid`（`appdata/apps` → `storage/backups/appdata/apps`）を維持。移行前は `appdata`/`storage` の `@pre-migration-*` スナップショット、カットオーバー前に `@pre-cutover-*` を取得。外部バックアップ先は既存運用に従う。 |

## 移行時の注意

- 既存の `/etc/nixos` 構成と旧コンテナはカットオーバーまで並走させ、削除しない。
- Phase 5 までは `nixos-deploy.timer` を停止する。旧コンテナと新ゲストで同じ共有データを同時書き込みしないよう、カットオーバー時に旧サービスを停止してから最終同期する。
- `storage/nextcloud` / `storage/immich` / `storage/open-webui` は既存データセットをスナップショット取得後に共有する。Nextcloud の新 NixOS 構成は `datadir=/var/lib/nextcloud` のまま `/var/lib/nextcloud/data` を共有データの `data/` に bind するため、移行時は既存ユーザーデータを `/srv/storage/nextcloud/data/` へ配置する。旧 nanoMuse の `storage/nanomuse` は参照を外したがデータは残している。
- Immich の NixOS 構成は PostgreSQL をローカルソケット/peer 認証で使うため、旧コンテナ DB は `pg_dump`/`pg_dumpall` で論理移行する。

## ローカル検証で確認した移行上の注意

- Immich の既存メディアは旧コンテナで root 所有だったため、新ゲストの `immich`（uid/gid 999）で書き込めるよう `chown -R 999:999 /srv/storage/immich` が必要。
- Nextcloud の新構成はデータディレクトリを `/srv/storage/nextcloud/data` に置く。旧データを移行する場合は旧 `/srv/storage/nextcloud` 配下のユーザーデータを `data/` へ移す。
- Tailscale の既存 `tailscale_authkey` 自体は有効。標準 auth key に `authKeyParameters.ephemeral = false` を付けると `?ephemeral=false` が付与されて `unable to validate API key` になるため、この設定を削除した。ゲストのタグは ACL の都合上すべて `tag:https` に統一し、既存キーのタグと一致させた。
- 全ゲストを `tag:https` に統一して Tailscale 接続と `tailscale serve` は成功した。ただし現行 ACL では `tag:https` ノード同士およびホスト（`demiurge-hv`）から `tag:https` ノードへの可視性・通信が許可されておらず、他ゲストの MagicDNS 名解決も NXDOMAIN になる。Runtime から Relay 等のゲスト間通信やホストからの管理アクセスには、ACL に `tag:https` -> `tag:https` / ホスト -> `tag:https` の許可ルールが必要。
