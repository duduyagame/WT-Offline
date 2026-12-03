  function doRespawn() {
    let request = this.lastRequestData
    let source = request == null ? null : this.getWtoBackupSourceForRequest(request)
    if (source != null) {
      let backup = this.getWtoBackupToken(request, source)
      if (backup == null || request?.wtoBackup != backup) {
        this.lastRequestData = null
        this.isApplyPressed = false
        this.checkReady()
        this.doSelectAircraft()
        return
      }
    }
    log("doRespawnPlayer called")
