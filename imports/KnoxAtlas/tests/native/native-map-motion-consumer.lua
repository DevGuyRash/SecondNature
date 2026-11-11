local MapMotion=require "KnoxAtlas/MapMotion"
for _,isometric in ipairs({false,true}) do
    for _,initial in ipairs({18,23.75}) do
        local api=resetNativeMap(isometric,initial)
        api:centerOn(1400,1700)
        local x,y=150,250
        local anchorX,anchorY=api:uiToWorldX(x,y),api:uiToWorldY(x,y)
        MapMotion.clusterZoom(api,{x=1400,y=1700},x,y,true)
        local expected=math.min(initial+0.5,24)
        assert(api:getZoomF()==expected and nativeTargetZoom()==expected,"Reduced motion must finish the native half-step immediately, including the native clamp")
        assert(math.abs(api:uiToWorldX(x,y)-anchorX)<0.002 and math.abs(api:uiToWorldY(x,y)-anchorY)<0.002,"Reduced cluster zoom must preserve the native world anchor")
        api=resetNativeMap(isometric,initial)
        MapMotion.clusterZoom(api,{x=1400,y=1700},x,y,false)
        assert(api:getZoomF()==initial and nativeTargetZoom()==expected,"Normal motion must retain native animated cluster zoom")
    end
end
print("PASS production cluster zoom against native map renderer in north/isometric projections and native zoom clamp")
