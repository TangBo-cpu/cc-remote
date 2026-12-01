# Visualize runtime

Runtime assets from OpenAI's bundled Visualize plugin, version 1.0.89.
The HTML wrapper follows the plugin's standalone renderer: an opaque-origin
`allow-scripts` iframe, restrictive CSP, and no app credentials or native JS API.

These files provide the shared styles, tabs, tooltips, icons, and iframe bridge.
The bridge's `data-host-theme` override follows the app's selected appearance.
Remote chart/widget modules still require an allowed CDN connection. Widget
state is not synchronized to Codex; browser storage is disabled in the app.
