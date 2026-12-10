#!/bin/bash
status="$(nmcli general status | grep -oh "\w*connect\w*")"

if [[ "$status" == "disconnected" ]]; then
  printf "Disconnected 󰤮⠀"
elif [[ "$status" == "connecting" ]]; then
  printf "Connecting 󱍸⠀"
elif [[ "$status" == "connected" ]]; then
  if nmcli -t -f TYPE,STATE device | grep -q '^ethernet:connected'; then
    #printf "Wierd In "
    printf "󰈀⠀\n"
  else
    #ssid="$(nmcli -g name connection show --active | awk 'NR==1')"
    #printf "$ssid  "
    strength="$(awk 'NR==3 {print $3}' /proc/net/wireless | sed 's/\.//g')"
    if [[ "$strength" =~ ^[0-9]+$ ]]; then
      pct=$(( strength * 100 / 70 ))
      if (( pct > 100 )); then
        pct=100
      fi
      if (( pct == 0 )); then
        printf "󰤯⠀\n"
      elif (( pct <= 25 )); then
        printf "󰤟⠀\n"
      elif (( pct <= 50 )); then
        printf "󰤢⠀\n"
      elif (( pct <= 75 )); then
        printf "󰤥⠀\n"
      else
        printf "󰤨⠀\n"
      fi
    else
      printf "Idk :))"
    fi
  fi
fi
