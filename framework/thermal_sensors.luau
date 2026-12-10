--!nonstrict

-- EC sensor IDs come from the legacy board temperature tables or the full
-- Devicetree node names on Zephyr boards. See README.md for firmware sources.
local legacyIntel = {
    F75303_Local = "Mainboard sensor",
    F75303_CPU = "CPU-area sensor",
    F75303_DDR = "Memory-area sensor",
    PECI = "CPU package (PECI)",
}

local laptop12 = {
    ["cpu_f75303@4d"] = "CPU-area sensor",
    ["top_skin_f75303@4d"] = "Top cover",
    ["local_f75303@4d"] = "Mainboard sensor",
    ["battery_temp@b"] = "Battery",
    ["charger_temp@9"] = "Charger",
    ["peci-temp"] = "CPU package (PECI)",
}

local laptop13Amd = {
    ["local_f75303@4d"] = "Mainboard sensor",
    ["cpu_f75303@4d"] = "CPU-area sensor",
    ["ddr_f75303@4d"] = "Memory-area sensor",
    ["cpu@4c"] = "AMD processor (SB-TSI)",
}

local marigold = {
    ["local_f75397@4c"] = "Voltage regulator area",
    ["cpu_f75303@4d"] = "CPU-area sensor",
    ["battery_temp@b"] = "Battery",
    ["ddr_f75303@4d"] = "Memory-area sensor",
    ["peci-temp"] = "CPU package (PECI)",
}

local sakura = {
    ["local_f75397@4c"] = "Mainboard ambient",
    ["cpu_f75303@4d"] = "Graphics power rail (VCCGT)",
    ["battery_temp@b"] = "Battery",
    ["ddr_f75303@4d"] = "Core power rail (VCC_CORE)",
    ["peci-temp"] = "CPU package (PECI)",
}

local laptop16 = {
    ["ambient_f75303@4d"] = "Mainboard ambient",
    ["charger_f75303@4d"] = "Charger",
    ["apu_f75303@4d"] = "Processor area",
    ["cpu@4c"] = "AMD processor (SB-TSI)",
    ["gpu_amb_f75303@4d"] = "Graphics module ambient",
    ["gpu_vr_f75303@4d"] = "Graphics voltage regulator",
    ["gpu_vram_f75303@4d"] = "Graphics memory",
    ["gpu_amdr23m@40"] = "Graphics processor",
    ["gpu_temp@40"] = "Graphics processor",
}

local desktop = {
    ["mainboard_power@4d"] = "Mainboard power",
    ["mainboard_memory@4d"] = "Mainboard memory",
    ["mainboard_ambient@4d"] = "Mainboard ambient",
    ["cpu@4c"] = "AMD processor (SB-TSI)",
    ["cpu_virtual@4c"] = "CPU (virtual sensor)",
}

local chromebook = {
    ["DDR and SOC"] = "Memory and processor area",
    Ambient = "Mainboard ambient",
}

local models = {
    ["Laptop"] = legacyIntel,
    ["Laptop (12th Gen Intel Core)"] = legacyIntel,
    ["Laptop (13th Gen Intel Core)"] = legacyIntel,
    ["Laptop 12 (13th Gen Intel Core)"] = laptop12,
    ["Laptop 12 (Intel Core Series 3)"] = laptop12,
    ["Laptop 13 (AMD Ryzen 7040Series)"] = laptop13Amd,
    ["Laptop 13 (AMD Ryzen 7040 Series)"] = laptop13Amd,
    ["Laptop 13 (AMD Ryzen AI 300 Series)"] = laptop13Amd,
    ["Laptop 13 (Intel Core Ultra Series 1)"] = marigold,
    ["Laptop 13 Pro (AMD Ryzen AI 300 Series)"] = laptop13Amd,
    ["Laptop 13 Pro (Intel Core Ultra Series 3)"] = sakura,
    ["Laptop 16 (AMD Ryzen 7040 Series)"] = laptop16,
    ["Laptop 16 (AMD Ryzen AI 300 Series)"] = laptop16,
    ["Desktop (AMD Ryzen AI Max 300 Series)"] = desktop,
    ["Desktop (AMD Ryzen AI Max 400 Series)"] = desktop,
    ["Banshee"] = chromebook,
}

return function(model, id)
    local names = models[model]
    local name = names and names[id]
    if not name then
        return id
    end
    local key = "sensor." .. name
    local translated = noctalia.tr(key)
    return if translated == key then name else translated
end
