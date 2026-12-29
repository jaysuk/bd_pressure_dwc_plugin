; pa_calibrate_live.g — bd_pressure PA calibration, plugin-driven variant
;
; Called by the BdPressurePA DWC plugin. Do NOT run manually — use pa_calibrate.g instead.
; The plugin sets parameters via global variables before calling this macro.
;
; Parameters set by plugin (all must exist before this macro runs):
;   global.bd_live_tool           tool number (extruder derived from tools[tool].extruders[0])
;   global.bd_live_nozzle_temp    nozzle temperature °C
;   global.bd_live_pa_start       PA sweep start value
;   global.bd_live_pa_step        PA increment per iteration
;   global.bd_live_steps          number of iterations
;   global.bd_live_warmup_steps   number of extrusion passes at PA=0 before sweep begins
;   global.bd_live_hotend_preset  hotend category string (custom/short/standard/highflow/bowden)
;   global.bd_live_low_speed      slow segment speed mm/min
;   global.bd_live_high_speed     fast segment speed mm/min
;   global.bd_live_travel_speed   travel speed mm/min
;   global.bd_live_z_height       Z height mm
;
; Files shared with the plugin:
;   /sys/pa_live_status.txt       progress, written here and polled by the plugin
;   /sys/pa_live_abort.txt        created by the plugin to stop the run at the next pass

; -----------------------------------------------------------------------
; Guard
; -----------------------------------------------------------------------
if !exists(global.bd_port) || !exists(global.bd_uart) || !exists(global.bd_baud)
    abort "bd_pressure: globals not initialised. Add M98 P""/sys/bd_globals.g"" to config.g and reboot"

if !exists(global.bd_live_tool)
    abort "bd_pressure: bd_live parameters not set — use the DWC plugin to start calibration"

; Discard an abort request left over from an earlier run
if fileexists("0:/sys/pa_live_abort.txt")
    M472 P"0:/sys/pa_live_abort.txt"

; -----------------------------------------------------------------------
; Parameters from plugin globals
; -----------------------------------------------------------------------
var tool          = global.bd_live_tool
var nozzle_temp   = global.bd_live_nozzle_temp
var pa_start      = global.bd_live_pa_start
var pa_step       = global.bd_live_pa_step
var steps         = global.bd_live_steps
var warmup_steps  = global.bd_live_warmup_steps
var bidirectional = global.bd_live_bidirectional
var hotend_preset = global.bd_live_hotend_preset
var low_speed     = global.bd_live_low_speed
var high_speed    = global.bd_live_high_speed
var travel_speed  = global.bd_live_travel_speed
var z_height      = global.bd_live_z_height

; -----------------------------------------------------------------------
; Line geometry
; -----------------------------------------------------------------------
var x_start  = {move.axes[0].min + (move.axes[0].max - move.axes[0].min) / 2 - 30}
var x_mid_l  = {var.x_start + 15}
var x_mid_r  = {var.x_start + 45}
var x_end    = {var.x_start + 60}
var y_pos    = {move.axes[1].min + (move.axes[1].max - move.axes[1].min) / 2}

var e_per_mm = 0.046322
var e_slow   = {15 * var.e_per_mm}
var e_fast   = {30 * var.e_per_mm}
var e_prime  = {60 * var.e_per_mm}

; -----------------------------------------------------------------------
; Checks
; -----------------------------------------------------------------------
; Reason the run stopped early; stays empty while all is well
var fail = ""

if job.file.fileName != null
    set var.fail = "a print job is active"
elif var.tool < 0 || var.tool >= #tools
    set var.fail = "tool " ^ var.tool ^ " does not exist"
elif tools[var.tool] == null
    set var.fail = "tool " ^ var.tool ^ " does not exist"
elif #tools[var.tool].extruders == 0
    set var.fail = "tool " ^ var.tool ^ " has no extruder"
elif var.steps < 1
    set var.fail = "steps must be at least 1"
elif var.x_start < move.axes[0].min || var.x_end > move.axes[0].max
    set var.fail = "60mm line does not fit on bed X axis"
elif var.z_height > move.axes[2].max
    set var.fail = "Z height is above the Z axis maximum"

if var.fail != ""
    echo >"0:/sys/pa_live_status.txt" {"state=error msg=" ^ var.fail}
    abort {"bd_pressure: " ^ var.fail}

var extruder = tools[var.tool].extruders[0]

; Remember the current pressure advance so that it can be put back if the run does not finish
var old_k0 = move.extruders[var.extruder].pressAdv.k0
var old_k1 = move.extruders[var.extruder].pressAdv.k1
var old_d  = move.extruders[var.extruder].pressAdv.d

; Log name is pa_YYYYMMDD_HHMMSS.csv, or pa_up<seconds>_<ms>.csv if the Duet clock is not set
var log_file = {"0:/sys/PA Calibration/pa_up" ^ state.upTime ^ "_" ^ state.msUpTime ^ ".csv"}
if state.time != null
    var ts = {state.time ^ ""}
    var day = {take(var.ts, 4) ^ take(drop(var.ts, 5), 2) ^ take(drop(var.ts, 8), 2)}
    var clock = {take(drop(var.ts, 11), 2) ^ take(drop(var.ts, 14), 2) ^ take(drop(var.ts, 17), 2)}
    set var.log_file = {"0:/sys/PA Calibration/pa_" ^ var.day ^ "_" ^ var.clock ^ ".csv"}

; -----------------------------------------------------------------------
; Step 1 — Home if needed
; -----------------------------------------------------------------------
if !move.axes[0].homed || !move.axes[1].homed || !move.axes[2].homed
    G28

; -----------------------------------------------------------------------
; Step 2 — Heat nozzle
; -----------------------------------------------------------------------
T{var.tool}
M118 P0 S"bd_pressure: heating nozzle..."
echo >"0:/sys/pa_live_status.txt" {"state=heating steps=" ^ var.steps}
M568 P{var.tool} S{var.nozzle_temp} A2
M116

; The plugin stops a run by creating this file, then sending M108 to end the wait above
if fileexists("0:/sys/pa_live_abort.txt")
    set var.fail = "aborted"

; -----------------------------------------------------------------------
; Step 3 — Raise Z, move to start, prime
; -----------------------------------------------------------------------
G90
M83

if var.fail == ""
    echo >"0:/sys/pa_live_status.txt" {"state=priming steps=" ^ var.steps}
    M118 P0 S{"bd_pressure: PA calibration — " ^ var.steps ^ " steps, X" ^ var.x_start ^ "–X" ^ var.x_end ^ " Y" ^ var.y_pos}
    G1 Z{var.z_height} F600
    G1 X{var.x_start} Y{var.y_pos} F{var.travel_speed}
    G1 F{var.high_speed}
    G1 X{var.x_end} Y{var.y_pos} E{var.e_prime}
    M400
    G4 P4000

; -----------------------------------------------------------------------
; Step 3b — Warm-up passes at PA=0 (sensor + hotend stabilisation)
; -----------------------------------------------------------------------
if var.fail == "" && var.warmup_steps > 0
    M572 D{var.extruder} S0
    echo >"0:/sys/pa_live_status.txt" {"state=warmup steps=" ^ var.steps ^ " warmup=" ^ var.warmup_steps ^ " log=" ^ var.log_file}
    M118 P0 S{"bd_pressure: warm-up — " ^ var.warmup_steps ^ " passes at PA=0"}
    var wu_fwd = true
    while iterations < var.warmup_steps
        if fileexists("0:/sys/pa_live_abort.txt")
            set var.fail = "aborted"
            break
        if var.wu_fwd || !var.bidirectional
            G1 X{var.x_start} Y{var.y_pos} F{var.travel_speed}
            G1 X{var.x_mid_l} Y{var.y_pos} F{var.low_speed}  E{var.e_slow}
            G1 X{var.x_mid_r} Y{var.y_pos} F{var.high_speed} E{var.e_fast}
            G1 X{var.x_end}   Y{var.y_pos} F{var.low_speed}  E{var.e_slow}
        else
            G1 X{var.x_mid_r} Y{var.y_pos} F{var.low_speed}  E{var.e_slow}
            G1 X{var.x_mid_l} Y{var.y_pos} F{var.high_speed} E{var.e_fast}
            G1 X{var.x_start} Y{var.y_pos} F{var.low_speed}  E{var.e_slow}
        set var.wu_fwd = !var.wu_fwd
        M400
        G4 P200

; -----------------------------------------------------------------------
; Step 4 — Device mode, read version and mode, write log header
; -----------------------------------------------------------------------
var device_mode = false
if var.fail == ""
    M575 P{global.bd_port} S2 B{global.bd_baud}  ; ensure known state before switching
    G4 P500
    M575 P{global.bd_port} S7 B{global.bd_baud}
    set var.device_mode = true
    G4 P1500

    M260.2 P{global.bd_port} S"ver;"
    G4 P300
    M261.2 P{global.bd_port} B1 V"bd_ver_raw"
    if result != 0
        set var.fail = "no reply from the sensor, check wiring and baud rate"

    if var.fail == ""
        M260.2 P{global.bd_port} S"c;"
        G4 P500
        M260.2 P{global.bd_port} S"mode;"
        G4 P300
        M261.2 P{global.bd_port} B1 V"bd_mode_raw"
        if result != 0
            set var.fail = "no reply from the sensor, check wiring and baud rate"
        elif var.bd_mode_raw[0] != 0
            set var.fail = "sensor did not enter PA mode, check firmware version"

    if var.fail == ""
        var ver_major = floor(var.bd_ver_raw[0] / 100)
        var ver_minor = floor(var.bd_ver_raw[0] - var.ver_major * 100)
        echo >{var.log_file}  {"# bd_pressure PA calibration"}
        echo >>{var.log_file} {"# date=" ^ state.time}
        echo >>{var.log_file} {"# rrf_version=" ^ boards[0].firmwareVersion}
        echo >>{var.log_file} {"# bd_version=bd_pressure-rrf-v" ^ var.ver_major ^ "." ^ var.ver_minor}
        echo >>{var.log_file} {"# mode=pa"}
        echo >>{var.log_file} {"# extruder=" ^ var.extruder ^ " nozzle_temp=" ^ var.nozzle_temp}
        echo >>{var.log_file} {"# pa_start=" ^ var.pa_start ^ " pa_step=" ^ var.pa_step ^ " steps=" ^ var.steps}
        echo >>{var.log_file} {"# hotend_preset=" ^ var.hotend_preset}
        echo >>{var.log_file} "iter,pa,res,lk,rk,Hk,Ha"

; -----------------------------------------------------------------------
; Step 5 — Calibration loop
; -----------------------------------------------------------------------
; The best step has the lowest res + 0.5 * |lk - rk|, the same score the DWC plugin uses.
; The first 2 steps are skipped as a safety margin; res = 0 means the sensor had no result.
var skip       = {min(2, var.steps - 1)}
var pa         = var.pa_start
var best_i     = -1
var best_score = 1000.0
var best_res   = 0
var fwd        = true

if var.fail == ""
    M118 P0 S"bd_pressure: starting PA calibration sweep..."

while var.fail == "" && iterations < var.steps
    if fileexists("0:/sys/pa_live_abort.txt")
        set var.fail = "aborted"
        break

    set var.pa = var.pa_start + iterations * var.pa_step
    M572 D{var.extruder} S{var.pa}

    echo >"0:/sys/pa_live_status.txt" {"state=running step=" ^ (iterations + 1) ^ " steps=" ^ var.steps ^ " pa=" ^ var.pa ^ " log=" ^ var.log_file}
    M118 P0 S{"bd_pressure: step " ^ (iterations + 1) ^ " of " ^ var.steps ^ " — PA " ^ var.pa}

    if var.fwd || !var.bidirectional
        G1 X{var.x_start} Y{var.y_pos} F{var.travel_speed}
        G1 X{var.x_mid_l} Y{var.y_pos} F{var.low_speed}  E{var.e_slow}
        G1 X{var.x_mid_r} Y{var.y_pos} F{var.high_speed} E{var.e_fast}
        G1 X{var.x_end}   Y{var.y_pos} F{var.low_speed}  E{var.e_slow}
    else
        G1 X{var.x_mid_r} Y{var.y_pos} F{var.low_speed}  E{var.e_slow}
        G1 X{var.x_mid_l} Y{var.y_pos} F{var.high_speed} E{var.e_fast}
        G1 X{var.x_start} Y{var.y_pos} F{var.low_speed}  E{var.e_slow}
    set var.fwd = !var.fwd
    M400
    G4 P200

    M260.2 P{global.bd_port} S"pdata;"
    G4 P200
    M261.2 P{global.bd_port} B5 V"bd_pa"
    if result != 0
        set var.fail = "sensor stopped replying during the sweep"
        break

    echo >>{var.log_file} {iterations ^ "," ^ var.pa ^ "," ^ var.bd_pa[0] ^ "," ^ var.bd_pa[1] ^ "," ^ var.bd_pa[2] ^ "," ^ var.bd_pa[3] ^ "," ^ var.bd_pa[4]}

    var score = {var.bd_pa[0] + 0.5 * abs(var.bd_pa[1] - var.bd_pa[2])}
    if iterations >= var.skip && var.bd_pa[0] > 0 && var.score < var.best_score
        set var.best_score = var.score
        set var.best_res   = var.bd_pa[0]
        set var.best_i     = iterations

if var.fail == "" && var.best_i < 0
    set var.fail = "the sensor returned no usable results"

; -----------------------------------------------------------------------
; Step 6 — Restore sensor and cool down (always, even after a failure)
; -----------------------------------------------------------------------
M400
if var.device_mode
    M260.2 P{global.bd_port} S"e;"
    G4 P500
    M575 P{global.bd_port} S2 B{global.bd_baud}
    G4 P500
M568 P{var.tool} A0

if var.fail != ""
    if var.old_k0 == var.old_k1
        M572 D{var.extruder} S{var.old_k0}
    else
        M572 D{var.extruder} S{var.old_k0, var.old_k1} L{var.old_d}
    if var.fail == "aborted"
        M472 P"0:/sys/pa_live_abort.txt"
        echo >"0:/sys/pa_live_status.txt" {"state=aborted steps=" ^ var.steps ^ " log=" ^ var.log_file}
        M118 P0 S"bd_pressure: calibration aborted, previous pressure advance restored"
        M99
    echo >"0:/sys/pa_live_status.txt" {"state=error msg=" ^ var.fail}
    abort {"bd_pressure: " ^ var.fail}

; -----------------------------------------------------------------------
; Step 7 — Apply result and report
; -----------------------------------------------------------------------
var best_pa = var.pa_start + var.best_i * var.pa_step
M572 D{var.extruder} S{var.best_pa}
echo >"0:/sys/PA Calibration/pa_result.g" {"M572 D" ^ var.extruder ^ " S" ^ var.best_pa}

; Written after the sensor is back in its normal mode, so the plugin cannot race the mode change
echo >"0:/sys/pa_live_status.txt" {"state=done steps=" ^ var.steps ^ " best_pa=" ^ var.best_pa ^ " best_res=" ^ var.best_res ^ " log=" ^ var.log_file}

M118 P0 S{"bd_pressure: calibration complete. Best PA = " ^ var.best_pa ^ " (res=" ^ var.best_res ^ ", step " ^ var.best_i ^ ")"}
M118 P0 S{"bd_pressure: log saved to " ^ var.log_file}

; Built in two parts because RRF rejects G-code lines longer than 255 characters
var msg = {"<b>Best Pressure Advance:</b> " ^ var.best_pa ^ "<br><br>Add to config.g:<br>M572 D" ^ var.extruder ^ " S" ^ var.best_pa}
set var.msg = {var.msg ^ "<br><br>See the <b>Log Viewer</b> tab for the analysis."}
M291 P{var.msg} R"bd_pressure PA Result" S1 T0
