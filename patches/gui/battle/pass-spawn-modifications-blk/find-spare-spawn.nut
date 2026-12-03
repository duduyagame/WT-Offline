  function doRespawn() {
    log("doRespawnPlayer called")
    this.doRespawnCalled = doRespawnPlayer()
    if (!this.doRespawnCalled) {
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
        markUsedItemCount(itemType.UNIVERSAL_SPARE, this.lastRequestData.spareUid)
        this.universalSpareUidForRespawn = ""
      }
