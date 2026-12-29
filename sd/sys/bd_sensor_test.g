; bd_sensor_test.g — UART self-test
;
; Called by the BdPressurePA DWC plugin (Setup tab). Replies with a single line:
;   ver_raw=<n> mode_raw=<0|1> mode2_raw=<0|1>
; mode_raw is read before c; (expect 1 = endstop), mode2_raw after it (expect 0 = pa).

if !exists(global.bd_port) || !exists(global.bd_baud)
    abort "bd_pressure: globals not initialised. Add M98 P""/sys/bd_globals.g"" to config.g and reboot"

var ok = true

M575 P{global.bd_port} S7 B{global.bd_baud}
G4 P300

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

M260.2 P{global.bd_port} S"c;"
G4 P500
M260.2 P{global.bd_port} S"mode;"
G4 P300
M261.2 P{global.bd_port} B1 V"mode2_raw"
if result != 0
    set var.ok = false

; Always restore endstop mode and the raw port, whether or not the sensor answered
M260.2 P{global.bd_port} S"e;"
G4 P200
M575 P{global.bd_port} S2 B{global.bd_baud}

if var.ok
    echo "ver_raw=" ^ var.ver_raw[0] ^ " mode_raw=" ^ var.mode_raw[0] ^ " mode2_raw=" ^ var.mode2_raw[0]
