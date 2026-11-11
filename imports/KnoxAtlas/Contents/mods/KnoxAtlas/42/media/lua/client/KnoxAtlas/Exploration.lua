local Exploration={}
local crossingError=2^-51

function Exploration.known(points,cellSize,bridge,pulse,budget)
    if type(cellSize)~="number" or cellSize<=0 or cellSize>=math.huge or cellSize%1~=0 or not points or #points<2 then return false end
    local function known(x,y)
        if budget then
            if budget.remaining<=0 then budget.exhausted=true; return false end
            budget.remaining=budget.remaining-1
        end
        if pulse then pulse() end
        return bridge:isExplored({x=math.floor((x+0.5)*cellSize),y=math.floor((y+0.5)*cellSize)})
    end
    for i=2,#points do
        local a,b=points[i-1],points[i]
        local x,y=math.floor(math.floor(a.x)/cellSize),math.floor(math.floor(a.y)/cellSize)
        local lastX,lastY=math.floor(math.floor(b.x)/cellSize),math.floor(math.floor(b.y)/cellSize)
        local dx,dy=b.x-a.x,b.y-a.y
        local stepX,stepY=dx>0 and 1 or -1,dy>0 and 1 or -1
        if not known(x,y) then return false end
        while x~=lastX or y~=lastY do
            if x==lastX then y=y+stepY
            elseif y==lastY then x=x+stepX
            else
                local tx=math.abs(((x+(dx>0 and 1 or 0))*cellSize-a.x)/dx)
                local ty=math.abs(((y+(dy>0 and 1 or 0))*cellSize-a.y)/dy)
                local difference=tx-ty
                local error=crossingError*(tx+ty)+2^-1073
                if difference < -error then x=x+stepX
                elseif difference > error then y=y+stepY
                else
                    if not known(x+stepX,y) or not known(x,y+stepY) then return false end
                    x=x+stepX; y=y+stepY
                end
            end
            if not known(x,y) then return false end
        end
    end
    return true
end

return Exploration
