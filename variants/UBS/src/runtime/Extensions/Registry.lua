-- Startup order is also the reverse restoration order.
return {
    { name = "avm_discovery", module = "AvmDiscovery" },
    { name = "lifetimeguard", module = "LifetimeGuard", setting = "lifetimeguard_enabled" },
    { name = "sks", module = "Sks", setting = "sks_optimization_enabled" },
}
