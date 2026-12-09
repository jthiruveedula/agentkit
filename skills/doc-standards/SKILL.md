---
name: doc-standards
description: Apply a professional house style to Word, Excel, PDF or PowerPoint files. Use when creating, formatting or polishing a docx, xlsx, pdf or pptx.
triggers: [docx, xlsx, house style, look professional, looks professional, look corporate, looks corporate, corporate, excel report, word document, polish pdf, format pdf]
on_demand: true
version: 0.1.0
allowed-tools: Read
---

# Doc Standards

A styling layer, not a document builder: it defines "professional" for the format-specific build skill. For the words themselves (grammar, de-AI rewrite of prose or slide text) use `humanizer`.

## Procedure

1. **Build with the right base skill for the format:**
   - Word → `docx` skill
   - Excel → `xlsx` skill
   - PDF → `pdf` skill
   - PowerPoint → `pptx` skill (HTML/web slide deck instead → `ext-slides`)

   Load that skill first for the actual file-format mechanics (this skill
   doesn't duplicate its API).

   Shaping the argument itself (structure, headlines, the closing ask)
   is `data-storytelling`; do that before styling a deck or report.

2. **Apply house style** from `reference/house-style.md` — palette,
   typography, table/chart formatting, layout, accessibility. Apply it in one pass.

3. **Never fabricate content to fill the style.** A placeholder cell/row
   beats an invented number, same as this repo's design rules. If the
   user hasn't supplied real data for a table or chart, ask or leave a
   clearly-labeled placeholder.

4. **State what you changed, briefly.** One line naming the palette/font
   applied — not a design essay. Example: *"Applied house style: Aptos +
   steel-blue accent, hairline table borders, freeze header row."*

5. **Verify the file:** open or render it and check fonts, palette, and table borders match `reference/house-style.md`; if not, fix and re-check until they do (max 3 attempts, then report what still fails).

## Reference

- `reference/house-style.md` — palette, typography, layout, accessibility. Read once per session unless the look changes.
