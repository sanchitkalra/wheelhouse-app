# M3 polish: deliberate deviations from design/

- Tab and dock-tab close buttons (x) are not in the canvas. 18x18, muted, hover = text colour + `hover` fill; the tab reserves 28px trailing space always so hover/selection never shifts layout. Tabs are therefore ~16px wider than the canvas.
- Pane shortcut hints are pane numbers (cmd-1, cmd-2) as in the canvas, shown only when split.
- Split divider is a 1px hairline with a 5px hit area; the canvas' drag-grip nub is omitted.
- Snapshots omit traffic lights (ImageRenderer has no window chrome) and render at 2x of 1440x900, so px comparisons against the 1650px canvas are scaled.
- Collapsed dock shows `Terminal <path>` left-aligned as in the canvas; open dock keeps the path right-aligned next to cmd-J.
