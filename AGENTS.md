# MacManager UI review

- Always use the Impeccable skill for UI changes, including small refinements. Load project context and critique the proposed layout before coding. Apply its native guidance using macOS conventions, then audit the rendered result before handoff. If the engine is unavailable, read the skill directly and disclose the limitation.
- Before building a view, identify the closest existing page and reuse its navigation, title, margins, and action placement.
- **Reject a screen inside a screen.** A sidebar destination gets one page title and one content area. Never wrap the entire page or its only form in a centered card, add a second page header, or repeat the surrounding window’s controls. Use cards only for distinct groups of content and sheets only for modal tasks.
- **Check the full window before calling UI work complete.** Compare the changed page with the reference page at minimum, sidebar breakpoint, and default sizes. Check light and dark appearances, empty and populated states, alignment, clipping, and duplicate controls. A passing build or an isolated component preview cannot satisfy this check.
- Fix violations and render again. Include the reference page name and a full-window screenshot or link in the handoff. Use sample data. If visual verification is blocked, state what remains unchecked.
- When changing the Apps table, test sorting with multiple simulators. Keep section order and disclosure state stable, and count each device once in Apps while retaining its separate history.

# Release signing

- Include the temporary signing keychain in the runner’s user search list and verify identity discovery there before invoking codesign. Restore the previous list on exit.
- Sign the final stapled ZIP for Sparkle, verify it against the app’s embedded public key and publish the signed appcast alongside the unchanged ZIP and checksum.

# Performance checks

- Measure scheduled refresh latency separately from an on-demand sample. Include helper startup in the latter and verify pause, resume and network availability after prefetch changes.
