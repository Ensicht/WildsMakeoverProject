local native = rawget(_G, "WMPStaticSession")
local entry_us = native and type(native.startup_clock_us) == "function" and native.startup_clock_us()
local Main = require("WildsMakeoverProject.Main")
Main.start(nil, nil, entry_us)
