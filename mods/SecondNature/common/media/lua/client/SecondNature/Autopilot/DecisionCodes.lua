-- The Log tab's own phase codes and their words. A leaf module: the Registry reads it
-- when it loads to reserve them, so no declaration (built-in or not) can reuse one,
-- whichever of the two modules loaded first or was loaded again.
return {
    -- What each job calls its own phases is declared with the job (Registry).
    starting="Checking needs and requirements",
    sleeping="Sleeping", resting="Resting", recovering="Waiting for recovery", ["recovery-idle"]="Monitoring needs",
    ["practice-care"]="Practicing for relief", reading="Reading for boredom", drinking="Drinking", eating="Eating",
    paincare="Managing pain", hygiene="Taking care of hygiene", restroom="Using the restroom",
    travelling="Walking for supplies or care", scouting="Checking supplies", returning="Returning borrowed supplies",
    transferring="Preparing a drink", preparing="Opening a supply", collecting="Collecting a supply",
    sitting="Sitting down", standing="Standing up", between="Leaving an opening for other actions",
    ["restoring-mask"]="Putting the mask back on", ["parking-bags"]="Setting bags down before practice", ["restoring-bags"]="Putting bags back on", ["bags-placed"]="Bag set down", ["bags-failed"]="Bag not set down properly", ["bags-not-restored"]="Bag not put back on", ["bags-restored"]="Bags back on",
    error="Stopped after an internal error", ["error-logged"]="An internal error was logged", player="You stopped Second Nature",
    died="Stopped: the survivor died", ["return-wait"]="Waiting to retry the way back", care="Taking a care break",
    resuming="Rechecking after a pause", stopped="Second Nature stopped", complete="Mode complete",
    ["current-action"]="Waiting for your current action", walking="Waiting for movement to settle",
    ["manual-input"]="Waiting for your controls to settle", ["recovery-danger"]="Careful: not safe here",
    ["inspection-open"]="Waiting while you use the map or a dialog", interrupted="Checking an interrupted action",
    ["settling-action"]="Waiting for the previous action to settle",
    ["admission-retry"]="Lifestyle did not start the practice",
    ["water-unavailable"]="No safe water confirmed", ["food-unavailable"]="No suitable food confirmed",
    ["water-restricted"]="The game is restricting drinking", ["food-restricted"]="The game is restricting eating",
    ["care-menu"]="Care paused for an open context menu", ["care-window"]="Care paused for an open game window",
    ["care-settle"]="Care is waiting for another action",
}
