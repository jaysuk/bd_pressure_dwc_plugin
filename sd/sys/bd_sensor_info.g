; bd_sensor_info.g — read firmware version, mode and trigger threshold from the sensor
;
; Called by the BdPressurePA DWC plugin (Setup tab). Replies with a single line:
;   ver_raw=<n> mode_raw=<0|1> threshold=<n>
;
; This has to be a macro: variables created from the DWC console are never discarded, so
; M261.2 V"..." sent directly from there only works once per boot.

if !exists(global.bd_port) || !exists(global.bd_baud)
    abort "bd_pressure: globals not initialised. Add M98 P""/sys/bd_globals.g"" to config.g and reboot"

var ok = true

M575 P{global.bd_port} S7 B{global.bd_baud}
G4 P100

M260.2 P{global.bd_port} S"ver;"
G4 P300
M261.2 P{global.bd_port} B1 V"ver_raw"
if result != 0
    set var.ok = false

M260.2 P{global.bd_port} S"mode;"
G4 P300
M261.2 P{global.bd_port} B1 V"mode_raw"
if result != 0
    set var.ok = false

M260.2 P{global.bd_port} S"Q;"
G4 P200
M261.2 P{global.bd_port} B1 V"threshold_raw"
if result != 0
    set var.ok = false

; Always restore raw mode, whether or not the sensor answered
M575 P{global.bd_port} S2 B{global.bd_baud}

if var.ok
    echo "ver_raw=" ^ var.ver_raw[0] ^ " mode_raw=" ^ var.mode_raw[0] ^ " threshold=" ^ var.threshold_raw[0]
