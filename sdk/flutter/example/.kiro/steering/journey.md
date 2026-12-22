---
inclusion: manual
---

# Journey Intelligence: analytics events

Use the `journey-intelligence` MCP tools for everything about analytics events in
this app. Do not run `journey` shell commands. Always pass `project_path` as the
absolute path of this workspace.

Start with the `add_analytics` prompt workflow: `setup_project`, `list_open_items`,
`get_event` for each event, then name events and parameters from what the code shows.
Explain the plan to the user in plain language and ask before calling `approve_event`.
After approval, insert the code shown by `get_event` and finish with `check_integration`.

The SDK is already set up in this app (`get_sdk_setup` confirms it).
