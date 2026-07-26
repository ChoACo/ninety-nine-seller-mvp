# Reimplementation reference data

These files are retained only as canonical inputs for a future implementation.
They are not Flutter runtime assets and the settings-only app does not load
or bundle them.

- `bgzt_template_202604.xlsx`: pinned source template
- `bgzt_catalog_202604.json`: extracted catalog
- `bgzt_catalog_202604.diff.json`: extraction difference record
- `bunjang_confirmed_clothing_categories_202604.json`: exactly 54
  user-confirmed gender, category, item, ID, and full-path mappings

Do not infer labels for IDs absent from the confirmed mapping.
