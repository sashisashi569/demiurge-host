# demiurge-host

`demiurge-hv` の NixOS 構成リポジトリ。単一の NixOS ホスト上で 4 台の
microVM（`nextcloud` / `immich` / `open-webui` / `open-terminal`）を
宣言的に管理し、GitHub Actions とホスト上の systemd timer で
`flake.lock` 更新・検証・リスク判定・デプロイを自動化する。

`open-webui` ゲストは Open WebUI 本体を、`open-terminal` ゲストはエージェントの
実行基盤・シェル・Nix・ブラウザセッションをホストする。両 VM はホスト専用の
内部ブリッジ `vmint0` と guest 側 nftables・ホスト側 bridge nftables で Open Terminal API (TCP 8000)
だけを許可し、Tailscale は使用しない。Android からは Conduit を Open WebUI
クライアントとして接続し、push 通知は Conduit Push function 経由で受け取る
（詳細は `docs/runbook.md`）。

## 主要ファイル

- `flake.nix` / `flake.lock`: nixpkgs (`nixos-26.11`), microvm.nix, sops-nix
- `hosts/demiurge-hv/`: ホスト設定（ネットワーク、ZFS、sops、deploy、backup）
- `modules/`: microvm host、ゲスト共通モジュール、per-VM secret 展開、deploy
- `vms/`: ゲストの NixOS 設定（`nextcloud` / `immich` / `open-webui` / `open-terminal`）
- `secrets/`: sops 暗号文（CI は復号鍵を持たない）
- `.github/workflows/`: `verify.yml`, `risk-gate.yml`, `update-flake.yml`
- `.github/upgrade-policy.yml`: 自動マージのリスク判定ポリシー
- `docs/runbook.md`: 運用手順・復旧・GitHub 初期設定
- `docs/phase0.md`: 実機調査に基づく Phase 0 判定メモ

## 検証

```bash
export NIX_CONFIG="experimental-features = nix-command flakes"
nix flake check
nix build .#nixosConfigurations.demiurge-hv.config.system.build.toplevel
```

詳細は `docs/runbook.md` を参照。
