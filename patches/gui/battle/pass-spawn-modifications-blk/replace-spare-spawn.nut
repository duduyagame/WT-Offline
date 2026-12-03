  function doRespawn() {
    let { ndbTryRead, ndbWrite, ndbExists, ndbDelete } = require("nestdb")
    let wtoBattle = ndbTryRead(["wto", "activeBattle"])
    let pendingPath = ["wto", "battleLog", "pendingSpare"]
    if (wtoBattle?.dailyFreeSparesLeft != null) {
      if (ndbExists(pendingPath))
        ndbDelete(pendingPath)
      let source = this.getWtoSpareSource(this.lastRequestData)
      let uid = this.lastRequestData?.spareUid ?? ""
      let needsDaily = source == "daily" && uid != DAILY_FREE_SPARE_UID
      let eligibleItems = source == "item" ? getUniversalSparesForUnit(getAircraftByName(this.lastRequestData.name)) : []
      let needsItem = source == "item" && (uid == "" || uid == DAILY_FREE_SPARE_UID
        || eligibleItems.findvalue(@(item) item.uids.contains(uid)) == null)
      if (source == "" || needsDaily || needsItem || (source == "vehicle" && uid != "")
        || (source == null && uid != "")) {
        this.universalSpareUidForRespawn = ""
        this.lastRequestData = null
        this.isApplyPressed = false
        this.checkReady()
        if (source == "")
          showInfoMsgBox(loc("crew_not_available"), "crew_not_available")
        else
          this.doSelectAircraft()
        return
      }
      if (source != null)
        ndbWrite(pendingPath, { unit = this.lastRequestData.name, source, uid })
    }

    log("doRespawnPlayer called")
    this.doRespawnCalled = doRespawnPlayer()
    if (!this.doRespawnCalled) {
      if (wtoBattle?.dailyFreeSparesLeft != null && ndbExists(pendingPath))
        ndbDelete(pendingPath)
      this.onApply()
      showInfoMsgBox(loc("msg/error_when_try_to_respawn"), "error_when_try_to_respawn", true)
      return
    }

    if (respawnWndState.beforeFirstFlightInSession)
      this.saveFirstSessionUnit()
    respawnWndState.beforeFirstFlightInSession = false
    broadcastEvent("PlayerSpawn", this.lastRequestData)
    if (this.lastRequestData) {
      if (this.lastRequestData.spareUid != "") {
        if (wtoBattle?.dailyFreeSparesLeft == null)
          markUsedItemCount(itemType.UNIVERSAL_SPARE, this.lastRequestData.spareUid)
        this.universalSpareUidForRespawn = ""
      }
