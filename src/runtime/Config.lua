-- Stable entry for callers of the original config module.
local Schema = require("WildsMakeoverProject.Config.Schema")
local Store = require("WildsMakeoverProject.Config.Store")

return {
    SCHEMA = Schema.SCHEMA,
    RULE_SCHEMA = Schema.RULE_SCHEMA,
    PATH = Schema.PATH,
    hunter_id = Schema.hunter_id,
    npc_id = Schema.npc_id,
    outfit_id = Schema.outfit_id,
    disabled_npcs = Schema.disabled_npcs,
    normalize = Schema.normalize,
    normalize_rules = Schema.normalize_rules,
    remote = Schema.remote,
    npc = Schema.npc,
    open = Store.open_legacy,
    open_rules = Store.open,
}
