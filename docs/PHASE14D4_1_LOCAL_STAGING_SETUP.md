# Phase 14D.4.1 - Local Supabase staging environment initialization

Status: isolated local CLI project initialized, runtime not started. No cloud project/branch, production database changes, linking, migrations, credentials, service deployment, or Windows system feature changes.

## Verified on Windows
- Node.js v24.19.0; npm registry reachable.
- Hardware virtualization and SLAT enabled; Windows hypervisor not running.
- Approximately 7.9 GiB usable physical RAM and 24.5 GiB free on C: at inspection.
- Docker and Podman commands absent; common installation paths checked. WSL executable returned installation help rather than a running distribution/status.
- Installed exact Supabase CLI 3.6.0 as a local dev dependency in %LOCALAPPDATA%\ScanSafe\Supabase-Staging (outside the application repository); package-lock.json generated.
- Ran CLI init successfully there. Version 3.6.0 creates supabase/config.jsonc, verified present. Initial verification expected the older TOML filename; corrected the check, without reinitializing or replacing config.
- CLI start help confirms local-only container startup. No stack startup attempted before runtime availability. No production environment file copied or changed. No local Auth tests yet.

## Next user action
Enable/update WSL 2 and install Docker Desktop using official Windows instructions. Administrator permission may be required for WSL system features and Windows may request restart. Save work before restarting; do not bypass administrator or device-owner controls. Docker Desktop currently lists 8 GB system RAM as a minimum, so this machine is near the minimum; close heavy applications and check free disk before image downloads. Confirm Windows compatibility before installing. No paid cloud resources are required for the local route.

Official references:
- https://supabase.com/docs/guides/local-development/cli/getting-started
- https://supabase.com/docs/guides/local-development/docker-and-native-runtimes (native experimental runtime does not support Windows)
- https://docs.docker.com/desktop/setup/install/windows-install/
- https://learn.microsoft.com/windows/wsl/install

The Supabase changelog markdown endpoint was inaccessible during this session; current runtime details were checked with Supabase documentation search.

## After runtime available
Verify Docker engine and WSL version, start only the separate local Supabase project. Do not run link, db push, remote reset, or apply candidate SQL against production. Use synthetic Auth and Storage records, adapt historical schema to real local Auth/Storage without fixture stubs, validate restricted service identity and current schema, then run integration and security acceptance. Local runtime and test-only credentials are not a production hosting solution. Phase 14D.4 remains open.