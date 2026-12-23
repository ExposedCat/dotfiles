#!/usr/bin/bash
set -u

. /usr/lib/tuned/functions

STATE_FILE=/run/dotfiles-server-power.state

find_nct_hwmon() {
    local hw name
    for hw in /sys/class/hwmon/hwmon*; do
        [[ -r "$hw/name" ]] || continue
        name=$(<"$hw/name")
        case "$name" in
            nct67*) printf '%s\n' "$hw"; return 0 ;;
        esac
    done
    return 1
}

write_sysfs() {
    local path=$1 value=$2
    [[ -w "$path" ]] && printf '%s' "$value" > "$path" 2>/dev/null || true
}

start() {
    modprobe -q nct6775 2>/dev/null || true

    local cpu cap
    for cpu in /sys/devices/system/cpu/cpu[0-9]*/cpufreq; do
        [[ -r "$cpu/amd_pstate_lowest_nonlinear_freq" ]] || continue
        cap=$(<"$cpu/amd_pstate_lowest_nonlinear_freq")
        write_sysfs "$cpu/scaling_max_freq" "$cap"
    done

    local hw
    if hw=$(find_nct_hwmon); then
        local save_state=false
        if [[ ! -s "$STATE_FILE" ]]; then
            save_state=true
            install -m 0600 /dev/null "$STATE_FILE"
        fi

        local enable_path ch rpm enable sel pt t p
        for enable_path in "$hw"/pwm[0-9]*_enable; do
            [[ -w "$enable_path" ]] || continue
            ch=${enable_path##*/pwm}
            ch=${ch%_enable}
            [[ -r "$hw/fan${ch}_input" ]] || continue
            rpm=$(<"$hw/fan${ch}_input")
            (( rpm > 0 )) || continue
            [[ -w "$hw/pwm${ch}_temp_sel" && -w "$hw/pwm${ch}_auto_point1_pwm" ]] || continue

            if "$save_state"; then
                enable=$(<"$hw/pwm${ch}_enable")
                sel=$(<"$hw/pwm${ch}_temp_sel")
                printf 'ch %s %s %s' "$ch" "$enable" "$sel" >> "$STATE_FILE"
                for pt in 1 2 3 4 5; do
                    t=$(<"$hw/pwm${ch}_auto_point${pt}_temp")
                    p=$(<"$hw/pwm${ch}_auto_point${pt}_pwm")
                    printf ' %s %s' "$t" "$p" >> "$STATE_FILE"
                done
                printf '\n' >> "$STATE_FILE"
            fi

            write_sysfs "$hw/pwm${ch}_enable" 5
            write_sysfs "$hw/pwm${ch}_temp_sel" 2
            write_sysfs "$hw/pwm${ch}_auto_point1_temp" 35000
            write_sysfs "$hw/pwm${ch}_auto_point1_pwm" 50
            write_sysfs "$hw/pwm${ch}_auto_point2_temp" 45000
            write_sysfs "$hw/pwm${ch}_auto_point2_pwm" 70
            write_sysfs "$hw/pwm${ch}_auto_point3_temp" 55000
            write_sysfs "$hw/pwm${ch}_auto_point3_pwm" 125
            write_sysfs "$hw/pwm${ch}_auto_point4_temp" 65000
            write_sysfs "$hw/pwm${ch}_auto_point4_pwm" 190
            write_sysfs "$hw/pwm${ch}_auto_point5_temp" 75000
            write_sysfs "$hw/pwm${ch}_auto_point5_pwm" 255
        done
    fi

    return 0
}

stop() {
    local hw
    if [[ -r "$STATE_FILE" ]] && hw=$(find_nct_hwmon); then
        local kind ch enable sel t1 p1 t2 p2 t3 p3 t4 p4 t5 p5
        while read -r kind ch enable sel t1 p1 t2 p2 t3 p3 t4 p4 t5 p5; do
            [[ "$kind" == ch ]] || continue
            write_sysfs "$hw/pwm${ch}_temp_sel" "$sel"
            write_sysfs "$hw/pwm${ch}_auto_point1_temp" "$t1"
            write_sysfs "$hw/pwm${ch}_auto_point1_pwm" "$p1"
            write_sysfs "$hw/pwm${ch}_auto_point2_temp" "$t2"
            write_sysfs "$hw/pwm${ch}_auto_point2_pwm" "$p2"
            write_sysfs "$hw/pwm${ch}_auto_point3_temp" "$t3"
            write_sysfs "$hw/pwm${ch}_auto_point3_pwm" "$p3"
            write_sysfs "$hw/pwm${ch}_auto_point4_temp" "$t4"
            write_sysfs "$hw/pwm${ch}_auto_point4_pwm" "$p4"
            write_sysfs "$hw/pwm${ch}_auto_point5_temp" "$t5"
            write_sysfs "$hw/pwm${ch}_auto_point5_pwm" "$p5"
            write_sysfs "$hw/pwm${ch}_enable" "$enable"
        done < "$STATE_FILE"
        rm -f "$STATE_FILE"
    fi

    write_sysfs /sys/devices/system/cpu/cpufreq/boost 1
    local cpu maxf
    for cpu in /sys/devices/system/cpu/cpu[0-9]*/cpufreq; do
        write_sysfs "$cpu/boost" 1
        [[ -r "$cpu/cpuinfo_max_freq" ]] || continue
        maxf=$(<"$cpu/cpuinfo_max_freq")
        write_sysfs "$cpu/scaling_max_freq" "$maxf"
    done

    return 0
}

process "$@"
