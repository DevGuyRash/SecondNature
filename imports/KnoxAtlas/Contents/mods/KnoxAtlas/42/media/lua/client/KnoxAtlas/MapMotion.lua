local MapMotion = {}

function MapMotion.clusterZoom(api,point,x,y,reduced)
    api:centerOn(point.x,point.y)
    if not reduced then api:zoomAt(x,y,-1);return end
    x,y=math.floor(x),math.floor(y)
    local anchorX,anchorY=api:uiToWorldX(x,y),api:uiToWorldY(x,y)
    api:setZoom(api:getZoomF()+0.5)
    local offsetX,offsetY=anchorX-api:uiToWorldX(x,y),anchorY-api:uiToWorldY(x,y)
    api:centerOn(api:getCenterWorldX()+offsetX,api:getCenterWorldY()+offsetY)
end

return MapMotion
