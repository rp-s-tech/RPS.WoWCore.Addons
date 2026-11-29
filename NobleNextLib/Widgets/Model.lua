local Widgets = LibStub("NobleNextLib-1.0").Widgets

-- Dressing emits asynchronous completion events too. Only showing or explicitly
-- resetting an actor may schedule a ready pass; those events cannot request one.
function Widgets.BindModelReady(model, render)
    if not model or type(render) ~= "function" then return end
    model._nnReadyRender = render
    if model._nnReadyRequest then return model._nnReadyRequest end
    local queued = false
    local function ready()
        queued = false
        if model._nnApplyingDress or model.IsVisible and not model:IsVisible() then return end
        if model.IsGeoReady and not model:IsGeoReady() then return end
        model._nnApplyingDress = true
        local ok, err = pcall(model._nnReadyRender, model)
        model._nnApplyingDress = nil
        if not ok then error(err) end
    end
    local function request()
        if model._nnApplyingDress or queued then return end
        model._nnDressSignature = nil
        model._nnDressResult = nil
        model._nnPendingProjection = nil
        queued = true
        if C_Timer and C_Timer.After then C_Timer.After(0, ready) else ready() end
    end
    model._nnReadyRequest = request
    model:HookScript("OnShow", request)
    return request
end
