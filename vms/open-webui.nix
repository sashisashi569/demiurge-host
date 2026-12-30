{ lib, pkgs, ... }:

let
  tailnetDomain = "tailf5a4e9.ts.net";
  domain = "open-webui.${tailnetDomain}";
  certFile = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
  privateIp = "10.78.0.1";
  terminalPrivateIp = "10.78.0.2";
in
{
  imports = [ ../modules/guest-common.nix ];

  demiurge.guest = {
    vmName = "open-webui";
    mem = 4096;
    vcpu = 2;
    varLibSize = 40960;
    tapId = "vm-open-webui";
    tailscaleServePort = 8080;
    privateNet = {
      enable = true;
      tapId = "int-webui";
      address = "${privateIp}/30";
    };
  };

  environment.sessionVariables.SSL_CERT_FILE = certFile;

  networking.nftables.enable = true;
  networking.firewall.allowPing = false;
  networking.firewall.extraInputRules = ''
    udp sport 67 udp dport 68 accept comment "DHCPv4 client"
  '';
  networking.nftables.tables.demiurge-webui-egress = {
    family = "inet";
    content = ''
      chain output {
        type filter hook output priority filter; policy accept;
        ip daddr 10.77.0.1 accept comment "DHCP/NAT gateway"
        ip daddr 10.77.0.0/24 drop comment "block direct access to other guests"
        ip daddr ${terminalPrivateIp} tcp dport 8000 accept comment "Open Terminal API"
        ip daddr 10.78.0.0/30 drop comment "only Open Terminal API over private link"
      }
    '';
  };

  services.open-webui = {
    enable = true;
    host = "127.0.0.1";
    port = 8080;
    environmentFile = "/run/vm-secrets/webui-env";
    environment = {
      TZ = "Asia/Tokyo";
      WEBUI_URL = "https://${domain}";
      SSL_CERT_FILE = certFile;
      ENABLE_OLLAMA_API = "False";
      ENABLE_OPENAI_API = "True";
      ENABLE_AUTOMATIONS = "True";
      ENABLE_AUTOMATION_WEBHOOKS = "True";
      ENABLE_CALENDAR = "True";
      USER_PERMISSIONS_FEATURES_AUTOMATIONS = "True";
      USER_PERMISSIONS_FEATURES_CALENDAR = "True";
      ENABLE_TOOLS = "True";
      ENABLE_FUNCTIONS = "True";
      ENABLE_TOOL_SERVERS = "True";
      ENABLE_PLUGINS = "True";
      BYPASS_MODEL_ACCESS_CONTROL = "True";
      ENABLE_WEB_SEARCH = "True";
      WEB_SEARCH_ENGINE = "duckduckgo";
      WEB_SEARCH_RESULT_COUNT = "3";
      BYPASS_WEB_SEARCH_EMBEDDING_AND_RETRIEVAL = "True";
      USER_PERMISSIONS_FEATURES_WEB_SEARCH = "True";
      DEFAULT_MODEL_METADATA = "{\"defaultFeatureIds\":[\"web_search\"],\"machineId\":\"open-terminal\",\"capabilities\":{\"web_search\":true,\"terminal\":true}}";
      ENABLE_SIGNUP = "False";
      ENABLE_VERSION_UPDATE_CHECK = "False";
      RAG_EMBEDDING_MODEL = "";
    };
  };

  systemd.services.open-webui = {
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    unitConfig.RequiresMountsFor = [ "/var/lib" "/run/vm-secrets" ];
    preStart = lib.mkBefore ''
      db="/var/lib/open-webui/data/webui.db"
      marker="/var/lib/open-webui/.web-search-defaults-applied"
      if [ ! -e "$marker" ]; then
        if [ -f "$db" ]; then
          ${pkgs.sqlite}/bin/sqlite3 "$db" <<'SQL'
INSERT INTO config (key, value, updated_at) VALUES ('web.search.enable', 'true', strftime('%s','now'))
  ON CONFLICT(key) DO UPDATE SET value=excluded.value, updated_at=excluded.updated_at;
INSERT INTO config (key, value, updated_at) VALUES ('web.search.engine', '"duckduckgo"', strftime('%s','now'))
  ON CONFLICT(key) DO UPDATE SET value=excluded.value, updated_at=excluded.updated_at;
INSERT INTO config (key, value, updated_at) VALUES ('web.search.bypass_embedding_and_retrieval', 'true', strftime('%s','now'))
  ON CONFLICT(key) DO UPDATE SET value=excluded.value, updated_at=excluded.updated_at;
SQL
        fi
        touch "$marker"
      fi
      feature_marker="/var/lib/open-webui/.web-search-default-feature-applied"
      if [ ! -e "$feature_marker" ]; then
        if [ -f "$db" ]; then
          ${pkgs.sqlite}/bin/sqlite3 "$db" <<'SQL'
INSERT OR IGNORE INTO config (key, value, updated_at) VALUES ('models.default_metadata', '{"defaultFeatureIds":["web_search"],"capabilities":{"web_search":true}}', strftime('%s','now'));
UPDATE config SET value='{"defaultFeatureIds":["web_search"],"capabilities":{"web_search":true}}', updated_at=strftime('%s','now')
  WHERE key='models.default_metadata' AND (value='{}' OR value IS NULL);
SQL
        fi
        touch "$feature_marker"
      fi
      machine_marker="/var/lib/open-webui/.machine-defaults-applied"
      if [ ! -e "$machine_marker" ]; then
        if [ -f "$db" ]; then
          ${pkgs.sqlite}/bin/sqlite3 "$db" <<'SQL'
UPDATE config
SET value=json_set(value, '$[0].config', json('{"access_grants":[{"principal_type":"user","principal_id":"*","permission":"read"}]}')),
    updated_at=strftime('%s','now')
WHERE key='machines.connections'
  AND json_valid(value)
  AND json_array_length(value) > 0
  AND json_extract(value, '$[0].config') IS NULL;
INSERT OR IGNORE INTO config (key, value, updated_at)
VALUES ('models.default_metadata', '{"defaultFeatureIds":["web_search"],"machineId":"open-terminal","capabilities":{"web_search":true,"terminal":true}}', strftime('%s','now'));
UPDATE config
SET value=json_set(json_set(value, '$.machineId', 'open-terminal'), '$.capabilities.terminal', json('true')),
    updated_at=strftime('%s','now')
WHERE key='models.default_metadata'
  AND json_valid(value)
  AND json_extract(value, '$.machineId') IS NULL;
SQL
        fi
        touch "$machine_marker"
      fi
      split_marker="/var/lib/open-webui/.split-terminal-vm-applied"
      if [ ! -e "$split_marker" ]; then
        if [ -f "$db" ]; then
          ${pkgs.sqlite}/bin/sqlite3 "$db" <<'SQL'
UPDATE config
SET value=json_set(value, '$[0].url', 'http://${terminalPrivateIp}:8000'),
    updated_at=strftime('%s','now')
WHERE key='machines.connections'
  AND json_valid(value)
  AND json_array_length(value) > 0
  AND json_extract(value, '$[0].id')='open-terminal';
SQL
        fi
        touch "$split_marker"
      fi
      owui_access_marker="/var/lib/open-webui/.terminal-owui-access-disabled-applied"
      if [ ! -e "$owui_access_marker" ]; then
        if [ -f "$db" ]; then
          ${pkgs.sqlite}/bin/sqlite3 "$db" <<'SQL'
UPDATE config
SET value=json_set(
      value,
      '$[0].config',
      json_set(
        COALESCE(json_extract(value, '$[0].config'), '{}'),
        '$.open_webui_access',
        json('false')
      )
    ),
    updated_at=strftime('%s','now')
WHERE key='machines.connections'
  AND json_valid(value)
  AND json_array_length(value) > 0
  AND json_extract(value, '$[0].id')='open-terminal';
SQL
        fi
        touch "$owui_access_marker"
      fi
    '';
  };
}
