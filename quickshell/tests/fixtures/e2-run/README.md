A run of patch E2's installer (`3c0c714`), as it left it, for `installer.sh` to restore with the current one. It was made by that installer, in the tests' own mock home, with configs of the user's already there.

- `journal.tsv`: its journal, with the home folder as `@HOME@`.
- `files/`: its backups, named by step.
- `after/`: the files as the run left them, by their path in the home folder.

It has the steps this installer no longer makes for compositor and matugen configs: `append` (4, 6, 8) and `replace` (3, 5). Don't edit any of it: the journal has the checksums.
