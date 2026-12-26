### Changed (every string in pt-BR)

- **The focus pages of Standard speak Brazilian Portuguese** (#1751): the Smart Focus page with its result tiles, charts and details, the Bahtinov mask page, the guide camera page and the collimation card. The words the rig sends about a run (curve fit, mode, what started it) are translated too.
- **Focus numbers have a decimal comma in Brazilian Portuguese** (#1751), in Standard and in Simple: "HFR 1,42", not "HFR 1.42". English keeps the point.
- Three English sentences on the focus pages now have US spelling: "Autofocus was canceled.", "Center spike" and "the center of the X" (#1751).

### Fixed (focus)

- **The Autofocus / Bahtinov mask switch is readable on a narrow page** (#1751): a label that did not fit was cut in half. It now stays on one line and gets smaller, and a fill marks the picked side in place of the check mark, also while a method runs.
- **Long and large text fits better on the focus pages** (#1751): on a narrow page, long rows of Details ran past the edge, and with text at twice the size an empty page lost its last lines. Now a long value goes under its name, and the page grows. The advice after a failed run no longer runs over Details, and on a narrow page the notice to focus the main telescope first is readable, with its button under the text.
- **The labels on a focus picture no longer cover each other** (#1751): on a small Bahtinov picture the legend covered the LIVE tag, and the zoom buttons covered the frame number.
