# M4 polish: deliberate deviations from design/8-project.png

- Project header adds a `...` overflow menu (rename, archive, delete worktree) next to the title; not in the canvas.
- Archived variant has no canvas frame: dashed "Archived" badge (Live is solid), only "Resume project", cards non-clickable and all glyphs settled.
- Worktree-missing banner has no canvas frame: error-tinted hairline, panel fill, single action button; session cards are disabled while it shows.
- Side column adds an inline "Add todo" row under Todos; PR rows use an SF Symbol branch glyph, not the canvas icon.
- Sidebar todo rows are always 26px. The repo chip is capped at 64px (tail-truncated) and the age never truncates, so the title yields first; full repo names are truncated in a 290px sidebar.
- Timeline day labels align with the card's left edge (56px), matching the canvas.
- Snapshots are 2x and omit window chrome (see m3-polish.md).
