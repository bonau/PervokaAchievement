Scripts for the upgrade and rollback checks in `.github/workflows/ci.yml`. They run with
`rails runner` inside real release images against one disposable database, in this order:

1. `seed_previous.rb` in the previous release
2. `verify_upgrade.rb` in this version
3. `before_rollback.rb` in this version: new awards, progress, notices and queued packets
4. `after_rollback.rb` in v1.6.0: reads the same data and processes that queue
5. `compare_snapshot.rb` in this version again

`snapshot.rb` is prepended to 3, 4 and 5. It works in v1.6.0 and in this version.
