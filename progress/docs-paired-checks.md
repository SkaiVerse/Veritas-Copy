# Paired Docs checks

Use a new local test library. Capture the same content on reference and candidate. Save private evidence outside Git. Record SHA, build, OS, scale, pane width, keyboard, appearance, reduced motion, action, direction, cancellation, start and settled frames, next key and reopen. Never report a successful visual comparison from a computed rectangle. The editor owner resolves deviations. Verification captures missing pairs.

## P1 · BM-03 BM-04 BM-12 BM-18 DS-21

Create a Doc with Start, blank line, a wrapping sentence containing an emoji, ONE, OMIT2, THREE, an image, page tile, folded toggle with child, table, Gallery and End. For the wrapped line use “A long paragraph 🌱 keeps its first and last lines together when the available width changes.” Repeat three times. Use a 600 pt content column, a 42 pt leading indent and a full-width page. Also test the narrowest Split pane, actual zoom limits, a scrolled page and a rotated pane.

| Action | Expected visible evidence |
|---|---|
| Start inactive on ONE. Pull right to select, pull right again. Repeat left and with opposite sign. | Finger-tracked band and right-hand mark. Other circles appear. Each release toggles once. Last removal exits. |
| Pause, reverse before commitment, cancel, start inside an active word selection. | No unintended change. Text handles, input composition and scroll remain available. |
| Extend through photo, reverse to zero and skip OMIT2 by tapping. | Only intended members stay filled. Return to ordinary controls on empty. Cancellation restores the pre-gesture set. |
| Hold the indented page. Repeat on another page after changing zoom. | From x=42 the 558 pt band ends at 600 in local points. Compare preview, selected fill and marker. Exclude gaps and dividers. |
| Select wrapped text, blank, final row and adjacent objects. | All lines in that row receive one matching band. Selection never paints into another row. |

Private reference 04, 01:39–01:48, 02:12–03:08 and 03:08–04:33, shows selection, reversal and mixed sets. Reference 15 is phone-only. Measure touch travel in both directions independently on iPad. Do not infer a threshold from a cancelled zero-distance sample.

## P2 · DS-19 AC-10 AC-11

Create two pages titled Same with distinct lines A and B. Add an upstream photo, a table and two manual breaks. Type NEXT below the first boundary. Add a paragraph above. Compare the moving gap, next caret and PDF page count against reference 06. Repeat after shrinking text, Undo, rotation and Reduce Motion. Record actual separation timing. A divider label is insufficient.

## P4 · CL-104

Use one dataset in Table, Gallery and Kanban. Rows Alpha, Alpha, Beta and A long title that wraps through several lines. Set first two states to Red, last two Blue, keep Green empty. Add a wide cover, a portrait cover and a blank preview. Hide one field. Compare direct insertion and Add View against reference 05. Use the same source for Small and Large in each viewport. Capture just before and after each grid breakpoint.

| Sample to collect | Small | Large | Medium rule |
|---|---|---|---|
| Threshold width and cover height | Unverified | Unverified | Midpoint rounded to physical pixels |
| Margin, gap, title baseline and radius | Unverified | Unverified | Preserve identical values, interpolate differences |
| Actual width and column count | Unverified | Unverified | Fit whole columns using threshold and spacing |

No identified matched endpoint pair in the indexed notes. Verification must capture both sizes before E01 sign-off. Check each fixture in single and both Split panes. Follow [the regression guide](../Regression/README.md) for automated and physical results.
