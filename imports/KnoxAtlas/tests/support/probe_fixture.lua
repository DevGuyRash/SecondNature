KnoxAtlasProbeFixtureRuns=(KnoxAtlasProbeFixtureRuns or 0)+1
if KnoxAtlasProbeFixtureFail then error("synthetic fixture execution failure") end
return {runs=KnoxAtlasProbeFixtureRuns},nil,"third fixture return"
