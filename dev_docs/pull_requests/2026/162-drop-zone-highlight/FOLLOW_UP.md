# Review fixes

- Switched both native file inputs to `sr-only` and added a `focus-within` ring to their labels. The item-form snapshot covers the shared attachment zone.
- Made the import zone itself a label. A LiveView regression test checks that its label target and its drop target both resolve to the rendered file input.
