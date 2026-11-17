# Godot iOS plugin builds

Builds the iOS plugins from [godot-sdk-integrations/godot-ios-plugins](https://github.com/godot-sdk-integrations/godot-ios-plugins)
(MIT) against a chosen Godot version's headers on GitHub's macOS runners.
This repo holds only the workflow, no game code.

Run: Actions > Build iOS plugins > Run workflow (inputs: Godot tag, plugins,
runner). The `.gdip` files and xcframeworks come out as the artifact
`ios-plugins`, and as base64 in the "Print them" step's log;
`ios_plugins_from_log.py run.log <dest>` unpacks them from a saved log
(`gh run view <id> --log > run.log`).
