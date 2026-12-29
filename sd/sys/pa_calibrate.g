; pa_calibrate.g — bd_pressure RRF-controlled Pressure Advance calibration
;
; Place this file in /sys/ on the Duet SD card.
; Run via: M98 P"/sys/pa_calibrate.g"
;
; Requirements:
;   - bd_pressure sensor connected via UART (WAFER/I2C connector)
;   - Firmware version: bd_pressure-rrf-v2.24 or later
;   - global.bd_port, global.bd_uart and global.bd_baud set via M98 P"/sys/bd_globals.g"
;
; How it works:
;   The nozzle is raised clear of the bed and moves XY while extruding —
;   slow→fast→slow — for each PA value.  The XY velocity creates the
;   pressure transient; the sensor scores it via pa.lib.
;   All 5 pa.lib metrics (res, lk, rk, Hk, Ha) are logged per iteration.

; -----------------------------------------------------------------------
; Guard — ensure bd_globals.g has been run (sets bd_port, bd_uart, bd_baud)
; -----------------------------------------------------------------------
if !exists(global.bd_port) || !exists(global.bd_uart) || !exists(global.bd_baud)
    abort "bd_pressure: globals not initialised. Add M98 P""/sys/bd_globals.g"" to config.g and reboot"

; -----------------------------------------------------------------------
; Parameters — edit these to match your printer and filament
; -----------------------------------------------------------------------
var tool            = 0      ; tool number (T0, T1, etc.)
var nozzle_temp     = 210    ; °C — nozzle temperature
var pa_start        = 0.0    ; starting PA value
var pa_step         = 0.005  ; PA increment per iteration
var steps           = 50     ; number of iterations
var warmup_steps    = 8      ; extrusion passes at PA=0 before sweep (not logged)

; Speeds — match your typical print speeds
var low_speed       = 1020   ; mm/min — slow ramp segments
var high_speed      = 10740  ; mm/min — fast segment
var travel_speed    = 18000  ; mm/min — travel between lines

; Z height — raised clear of bed, nozzle not touching surface
var z_height        = 50     ; mm
var hotend_preset   = "custom"

; -----------------------------------------------------------------------
; Line geometry — 60mm total, X-only
; Slow 15mm → fast 30mm → slow 15mm, centred on bed X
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
M568 P{var.tool} S{var.nozzle_temp} A2
M116

; -----------------------------------------------------------------------
; Step 3 — Raise Z, move to start, prime
; -----------------------------------------------------------------------
G90
M83

if var.fail == ""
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
    M118 P0 S{"bd_pressure: warm-up — " ^ var.warmup_steps ^ " passes at PA=0"}
    while iterations < var.warmup_steps
        G1 X{var.x_start} Y{var.y_pos} F{var.travel_speed}
        G1 X{var.x_mid_l} Y{var.y_pos} F{var.low_speed}  E{var.e_slow}
        G1 X{var.x_mid_r} Y{var.y_pos} F{var.high_speed} E{var.e_fast}
        G1 X{var.x_end}   Y{var.y_pos} F{var.low_speed}  E{var.e_slow}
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

if var.fail == ""
    M118 P0 S"bd_pressure: starting PA calibration sweep..."

while var.fail == "" && iterations < var.steps
    set var.pa = var.pa_start + iterations * var.pa_step
    M572 D{var.extruder} S{var.pa}

    M118 P0 S{"bd_pressure: step " ^ (iterations + 1) ^ " of " ^ var.steps ^ " — PA " ^ var.pa}

    G1 X{var.x_start} Y{var.y_pos} F{var.travel_speed}
    G1 X{var.x_mid_l} Y{var.y_pos} F{var.low_speed}  E{var.e_slow}
    G1 X{var.x_mid_r} Y{var.y_pos} F{var.high_speed} E{var.e_fast}
    G1 X{var.x_end}   Y{var.y_pos} F{var.low_speed}  E{var.e_slow}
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
    abort {"bd_pressure: " ^ var.fail}

; -----------------------------------------------------------------------
; Step 7 — Apply result and report
; -----------------------------------------------------------------------
var best_pa = var.pa_start + var.best_i * var.pa_step
M572 D{var.extruder} S{var.best_pa}
echo >"0:/sys/PA Calibration/pa_result.g" {"M572 D" ^ var.extruder ^ " S" ^ var.best_pa}

M118 P0 S{"bd_pressure: calibration complete. Best PA = " ^ var.best_pa ^ " (res=" ^ var.best_res ^ ", step " ^ var.best_i ^ ")"}
M118 P0 S{"bd_pressure: log saved to " ^ var.log_file}

; Built in two parts because RRF rejects G-code lines longer than 255 characters
var msg = {"<b>Best Pressure Advance:</b> " ^ var.best_pa ^ "<br><br>Add to config.g:<br>M572 D" ^ var.extruder ^ " S" ^ var.best_pa}
set var.msg = {var.msg ^ "<br><br>Log: " ^ var.log_file}
M291 P{var.msg} R"bd_pressure PA Result" S2
