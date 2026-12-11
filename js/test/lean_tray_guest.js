// Bytecode-only guest for the "lean:" test in CapsHermes/cap_mount_ext_wbtest.mbt:
// __host.tray materializes (cap helpers), object setMenu, onTrayEvent chained
// onto an existing __hostEvent listener.
(function () {
  const g = globalThis;
  g.__leanSeen = "";
  g.__leanRaw = "";
  g.__hostEvent = function (ch) {
    g.__leanRaw += ch + ";";
  };
  const t = g.__host.tray;
  const created = t.create("t1", "App");
  const menu = t.setMenu("t1", [
    { id: "cb", label: "Auto", type: "checkbox" },
    { type: "separator" },
    { id: "x", label: "Quit", accelerator: "CmdOrCtrl+Q" },
  ]);
  g.__leanOff = t.onTrayEvent(function (e) {
    g.__leanSeen += e.trayId + "/" + e.type + "/" + e.itemId + ";";
  });
  g.__leanSetup = [
    created,
    menu,
    typeof g.__leanOff,
    Object.keys(g).indexOf("__hostCapHelpers"),
  ].join(",");
})();
