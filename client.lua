local S = {
    active = false,
    step = 0,
    vehicle = nil,
    vehicleNet = nil,
    pickupPed = nil,
    deliveryPed = nil,
    package = nil,
    tracker = nil,
    blip = nil,
    policeBlips = {},
    cpIndex = 1,
    pickup = nil,
    delivery = nil,
    checkpoints = {},
    pickupDone = false,
    deliveryDone = false
}

local Police = {
    active = false,
    loop = false
}

-- ================= NUI HUD =================
local function updateHUD()
    if not S.active then
        SendNUIMessage({show = false})
        return
    end

    local labels = {
        [1]="Véhicule",
        [2]="Monte dedans",
        [3]="Pickup",
        [4]="Récupère",
        [5]="Coffre",
        [6]="Route",
        [7]="Tracker",
        [8]="Livraison",
        [9]="Don",
        [10]="Retour"
    }

    SendNUIMessage({
        show = true,
        step = S.step,
        label = labels[S.step] or "..."
    })
end

-- ================= UTILS =================
local function loadModel(model)
    local hash = joaat(model)
    RequestModel(hash)
    while not HasModelLoaded(hash) do Wait(0) end
    return hash
end

local function vec3(v) return vector3(v.x, v.y, v.z) end

local function createBlip(coords, data)
    if not coords then return end
    if S.blip then RemoveBlip(S.blip) end

    S.blip = AddBlipForCoord(coords.x, coords.y, coords.z)
    SetBlipSprite(S.blip, data.sprite)
    SetBlipColour(S.blip, data.color)
    SetBlipScale(S.blip, data.scale)
    SetBlipRoute(S.blip, true)
end

-- ================= KEYS =================
local function giveKeys(vehicle)
    if not Config.Vehicle.useKeys then return end
    local plate = GetVehicleNumberPlateText(vehicle)

    if GetResourceState("qb-vehiclekeys") == "started" then
        TriggerEvent("vehiclekeys:client:SetOwner", plate)
    elseif GetResourceState("qs-vehiclekeys") == "started" then
        exports["qs-vehiclekeys"]:GiveKeys(vehicle)
    elseif GetResourceState("wasabi_carlock") == "started" then
        exports["wasabi_carlock"]:GiveKey(plate)
    elseif Config.CustomKeys and Config.CustomKeys.give then
        Config.CustomKeys.give(vehicle, plate)
    end
end

local function removeKeys(vehicle)
    if not Config.Vehicle.useKeys then return end
    local plate = GetVehicleNumberPlateText(vehicle)

    if GetResourceState("qb-vehiclekeys") == "started" then
        TriggerEvent("vehiclekeys:client:RemoveKeys", plate)
    elseif GetResourceState("qs-vehiclekeys") == "started" then
        exports["qs-vehiclekeys"]:RemoveKeys(vehicle)
    elseif GetResourceState("wasabi_carlock") == "started" then
        exports["wasabi_carlock"]:RemoveKey(plate)
    elseif Config.CustomKeys and Config.CustomKeys.remove then
        Config.CustomKeys.remove(vehicle, plate)
    end
end

-- ================= PACKAGE =================
local function takePackage()
    local ped = PlayerPedId()

    S.package = CreateObject(loadModel(Config.Package.model), 0,0,0, true,true,true)

    AttachEntityToEntity(S.package, ped, GetPedBoneIndex(ped, 57005),
        Config.Package.offset.x,
        Config.Package.offset.y,
        Config.Package.offset.z,
        0,0,0,true,true,false,true,1,true)

    RequestAnimDict("anim@heists@box_carry@")
    while not HasAnimDictLoaded("anim@heists@box_carry@") do Wait(0) end
    TaskPlayAnim(ped,"anim@heists@box_carry@","idle",8.0,-8.0,-1,49,0,false,false,false)

    lib.notify({description = "Colis récupéré"})
end

local function putInTrunk()
    SetVehicleDoorOpen(S.vehicle,5,false,false)
    Wait(800)

    if S.package then
        DeleteEntity(S.package)
        S.package = nil
    end

    ClearPedTasks(PlayerPedId())
    SetVehicleDoorShut(S.vehicle,5,false)

    lib.notify({description = "Colis chargé"})
end

-- ================= TRACKER =================
local function attachTracker()
    if not Config.Tracker.enabled or not S.vehicle then return end

    local model = loadModel(Config.Tracker.prop)

    S.tracker = CreateObject(model, 0.0, 0.0, 0.0, true, true, true)

    -- 🔥 réseau propre
    local netId = NetworkGetNetworkIdFromEntity(S.tracker)
    SetNetworkIdCanMigrate(netId, true)
    SetNetworkIdExistsOnAllMachines(netId, true)

    AttachEntityToEntity(
        S.tracker,
        S.vehicle,
        0,
        Config.Tracker.offset.x,
        Config.Tracker.offset.y,
        Config.Tracker.offset.z,
        0.0, 0.0, 0.0,
        true, true, false, true, 1, true
    )
end

local function removeTracker()
    if not Config.Tracker.enabled then return end
    if not S.tracker then return end
    if S.step ~= 7 then return end

    -- 🔥 récupère le contrôle réseau
    if not NetworkHasControlOfEntity(S.tracker) then
        NetworkRequestControlOfEntity(S.tracker)
        local timeout = 0
        while not NetworkHasControlOfEntity(S.tracker) and timeout < 50 do
            Wait(0)
            timeout += 1
        end
    end

    if DoesEntityExist(S.tracker) then
        DetachEntity(S.tracker, true, true)
        DeleteEntity(S.tracker)
    end

    S.tracker = nil

    -- 🔥 une seule synchro serveur
    TriggerServerEvent("gofast:tracker:remove")

    lib.notify({description = "Tracker retiré"})
end

-- ================= RESET =================
local function reset()
    local ped = PlayerPedId()

    if S.vehicle and DoesEntityExist(S.vehicle) then
        removeKeys(S.vehicle)
        DeleteEntity(S.vehicle)
    end

    if S.pickupPed then DeleteEntity(S.pickupPed) end
    if S.deliveryPed then DeleteEntity(S.deliveryPed) end
    if S.package then DeleteEntity(S.package) end
    if S.tracker then DeleteEntity(S.tracker) end

    if S.blip then RemoveBlip(S.blip) end

    for _, b in pairs(S.policeBlips) do
        RemoveBlip(b)
    end

    S.policeBlips = {}

    TriggerServerEvent("gofast:police:stop")

    ClearPedTasks(ped)

    -- reset state propre
    S.active = false
    S.step = 0
    S.cpIndex = 1
    S.pickupDone = false
    S.deliveryDone = false

    Police.active = false
    Police.loop = false

    SendNUIMessage({show = false})
end

-- ================= START =================
RegisterNetEvent("gofast:start", function(id, route, vehicle)
    reset()

    local m = Config.Missions[id]
    if not m then return end

    S.active = true
    S.step = 1

    TriggerServerEvent("gofast:step", 1)
    updateHUD()

    S.pickup = vec3(route.pickup)
    S.delivery = vec3(route.delivery)
    S.checkpoints = route.checkpoints or {}
    S.cpIndex = 1

    local model = loadModel(vehicle)
    local spawn = Config.Vehicle.spawn

    S.vehicle = CreateVehicle(model, spawn.x, spawn.y, spawn.z, spawn.w, true, false)
    SetEntityAsMissionEntity(S.vehicle, true, true)
    SetVehicleOnGroundProperly(S.vehicle)

    giveKeys(S.vehicle)

    S.vehicleNet = NetworkGetNetworkIdFromEntity(S.vehicle)
    SetNetworkIdCanMigrate(S.vehicleNet, true)

    TriggerServerEvent("gofast:registerVehicle", S.vehicleNet)

    attachTracker()
    createBlip(vec3(spawn), Config.Blips.vehicle)
end)

-- ================= SAFE RESET =================
local function safeReset()
    if S.active then
        TriggerServerEvent("gofast:cancel") -- 🔥 sync server
    end
    reset()
end

-- ================= FLOW =================
CreateThread(function()
    while true do
        Wait(200)

        if not S.active then goto skip end

        updateHUD()

        local ped = PlayerPedId()
        local coords = GetEntityCoords(ped)

        -- 🚨 véhicule supprimé
        if S.vehicle and not DoesEntityExist(S.vehicle) then
            safeReset()
            goto skip
        end

        -- 🚨 trop loin véhicule
        if S.vehicle and #(coords - GetEntityCoords(S.vehicle)) > Config.Core.maxDistanceBetweenSteps then
            safeReset()
            goto skip
        end

        -- ================= STEP 1 =================
        if S.step == 1 and #(coords - vec3(Config.Vehicle.spawn)) < 10 then
            S.step = 2
            TriggerServerEvent("gofast:step", 2)
            createBlip(S.pickup, Config.Blips.pickup)
        end

        -- ================= VEHICLE =================
        if S.step == 2 and GetVehiclePedIsIn(ped, false) == S.vehicle then
            S.step = 3
            TriggerServerEvent("gofast:step", 3)
        end

        -- ================= PICKUP =================
        if S.step == 3 and not S.pickupDone and #(coords - S.pickup) < 30 then
            S.pickupDone = true

            S.pickupPed = CreatePed(0, loadModel(Config.PickupPed.model),
                S.pickup.x, S.pickup.y, S.pickup.z-1, 0.0, false, true)

            FreezeEntityPosition(S.pickupPed, true)

            exports.ox_target:addLocalEntity(S.pickupPed,{
                {
                    label = Config.PickupPed.label,
                    onSelect = function()

                        if IsPedInAnyVehicle(ped, false) then
                            lib.notify({description = "Descend du véhicule"})
                            return
                        end

                        takePackage()
                        DeleteEntity(S.pickupPed)

                        S.step = 5
                        TriggerServerEvent("gofast:step", 5)
                    end
                }
            })

            S.step = 4
        end

        -- ================= TRUNK =================
        if S.step == 5 and S.vehicle and #(coords - GetEntityCoords(S.vehicle)) < Config.Distance.trunk then
            if IsControlJustPressed(0,38) then

                putInTrunk()
                TriggerServerEvent("gofast:putInTrunk")

                S.cpIndex = 1
                if S.checkpoints[1] then
                    createBlip(S.checkpoints[1], Config.Blips.checkpoint)
                end

                S.step = 6
                TriggerServerEvent("gofast:step", 6)
            end
        end

        -- ================= CHECKPOINT =================
        if S.step == 6 then
            local cp = S.checkpoints[S.cpIndex]

            if cp and #(coords - cp) < Config.Distance.checkpoint then
                S.cpIndex = S.cpIndex + 1

                if S.checkpoints[S.cpIndex] then
                    createBlip(S.checkpoints[S.cpIndex], Config.Blips.checkpoint)
                else
                    createBlip(S.delivery, Config.Blips.delivery)
                    S.step = 7
                    TriggerServerEvent("gofast:step", 7)
                end
            end
        end

        -- ================= TRACKER (🔥 FIX MANQUANT) =================
        if S.step == 7 and S.vehicle and #(coords - GetEntityCoords(S.vehicle)) < 3 then
            if IsControlJustPressed(0,38) then
                removeTracker()

                S.step = 8
                TriggerServerEvent("gofast:step", 8)
            end
        end

        -- ================= DELIVERY =================
        if S.step == 8 and not S.deliveryDone and #(coords - S.delivery) < 30 then
            S.deliveryDone = true

            S.deliveryPed = CreatePed(0, loadModel(Config.DeliveryPed.model),
                S.delivery.x, S.delivery.y, S.delivery.z-1, 0.0, false, true)

            FreezeEntityPosition(S.deliveryPed, true)

            exports.ox_target:addLocalEntity(S.deliveryPed,{
                {
                    label = Config.DeliveryPed.label,
                    onSelect = function()

                        if IsPedInAnyVehicle(ped, false) then
                            lib.notify({description = "Livraison à pied uniquement"})
                            return
                        end

                        DeleteEntity(S.deliveryPed)

                        createBlip(Config.Return.coords, Config.Blips.returnPoint)

                        S.step = 10
                        TriggerServerEvent("gofast:step", 10)
                    end
                }
            })

            S.step = 9
        end

        -- ================= FIN =================
        if S.step == 10 and #(coords - Config.Return.coords) < Config.Return.radius then
            TriggerServerEvent("gofast:finish")
            reset()
        end

        ::skip::
    end
end)
-- ================= POLICE =================

RegisterNetEvent("gofast:police:add", function(src, coords)
    if not coords or not coords.x then return end

    if S.policeBlips[src] and DoesBlipExist(S.policeBlips[src]) then
        RemoveBlip(S.policeBlips[src])
    end

    local blip = AddBlipForCoord(coords.x, coords.y, coords.z)

    SetBlipSprite(blip, Config.Blips.police.sprite)
    SetBlipColour(blip, Config.Blips.police.color)
    SetBlipScale(blip, Config.Blips.police.scale)

    -- 🔴 clignotement
    SetBlipFlashes(blip, true)
    SetBlipFlashInterval(blip, 500)

    BeginTextCommandSetBlipName("STRING")
    AddTextComponentString("🚨 Gofast en cours")
    EndTextCommandSetBlipName(blip)

    S.policeBlips[src] = blip
    Police.active = true

    -- 🔔 notif police
    lib.notify({
        title = "Dispatch",
        description = "Un véhicule suspect est tracé",
        type = "error"
    })
end)

RegisterNetEvent("gofast:police:update", function(src, coords)
    if not coords or not coords.x then return end

    local blip = S.policeBlips[src]
    if blip and DoesBlipExist(blip) then
        SetBlipCoords(blip, coords.x, coords.y, coords.z)
    end
end)

RegisterNetEvent("gofast:police:remove", function(src)
    local blip = S.policeBlips[src]

    if blip and DoesBlipExist(blip) then
        RemoveBlip(blip)
    end

    S.policeBlips[src] = nil

    if next(S.policeBlips) == nil then
        Police.active = false
    end
end)

-- ================= UPDATE POSITION =================
CreateThread(function()
    while true do
        -- 🔥 ping aléatoire (réaliste)
        Wait(math.random(Config.Police.updateInterval, Config.Police.updateInterval + 3000))

        if not S.active then goto skip end
        if not S.vehicle or not DoesEntityExist(S.vehicle) then goto skip end
        if not S.tracker or not DoesEntityExist(S.tracker) then goto skip end

        local coords = GetEntityCoords(S.vehicle)

        if coords and coords.x then
            -- 📡 légère imprécision GPS
            local fakeCoords = coords + vector3(
                math.random(-15,15),
                math.random(-15,15),
                0
            )

            TriggerServerEvent("gofast:police:update", fakeCoords)
        end

        ::skip::
    end
end)

-- ================= DISTANCE HUD =================
CreateThread(function()
    while true do
        Wait(500)

        if not Police.active then goto skip end
        if not S.vehicle or not DoesEntityExist(S.vehicle) then goto skip end

        local ped = PlayerPedId()
        local pCoords = GetEntityCoords(ped)
        local vCoords = GetEntityCoords(S.vehicle)

        local dist = #(pCoords - vCoords)

        -- 📏 affiche distance
        lib.showTextUI("Distance cible : "..math.floor(dist).."m")

        ::skip::
    end
end)

-- ================= PED =================
CreateThread(function()
    local p = Config.Ped

    local ped = CreatePed(0, loadModel(p.model),
        p.coords.x, p.coords.y, p.coords.z-1, p.coords.w,
        false, true)

    FreezeEntityPosition(ped, true)
    SetEntityInvincible(ped, true)
    TaskStartScenarioInPlace(ped, p.scenario, 0, true)

    local talking = false

    exports.ox_target:addLocalEntity(ped,{
        {
            label = p.label,
            icon = "fa-solid fa-comment",
            onSelect = function()
                if S.active or talking then return end
                talking = true

                CreateThread(function()

                    lib.notify({description = "Hey... j'ai un gofast pour toi."})
                    Wait(2500)

                    lib.notify({description = "C'est risqué... mais ça paye bien."})
                    Wait(2500)

                    lib.registerContext({
                        id = 'gofast_choice',
                        title = Config.Dialogue.pedName,
                        options = {
                            {
                                title = "Accepter",
                                onSelect = function()
                                    local options = {}

                                    for i, m in ipairs(Config.Missions) do
                                        options[#options+1] = {
                                            title = m.label,
                                            description = "$"..m.reward,
                                            onSelect = function()
                                                TriggerServerEvent("gofast:start", i)
                                            end
                                        }
                                    end

                                    lib.registerContext({
                                        id = 'gofast_menu',
                                        title = Config.Dialogue.pedName,
                                        options = options
                                    })

                                    lib.showContext('gofast_menu')
                                end
                            },
                            {
                                title = "Refuser",
                                onSelect = function()
                                    lib.notify({description = "Reviens plus tard."})
                                end
                            }
                        }
                    })

                    lib.showContext('gofast_choice')

                    talking = false
                end)
            end
        }
    })
end)