#!/usr/bin/bash
mkdir -p ~/.cache/albumart

url=$(playerctl metadata mpris:artUrl 2>/dev/null)
artist=$(playerctl metadata xesam:artist 2>/dev/null)
album=$(playerctl metadata xesam:album 2>/dev/null)
metadata=$(printf '%s - %s' "$artist" "$album" | tr '/' '_')

if [ -z "$url" ] || [ "$url" == "No player found" ]; then
    exit
elif [ -f ~/.cache/albumart/"$metadata".png ]; then
    echo ~/.cache/albumart/"$metadata".png
else
    tmp=$(mktemp ~/.cache/albumart/.tmp.XXXXXX)
    if curl -s "$url" -o "$tmp" && magick "$tmp" "png:$tmp.out" && mv -f "$tmp.out" ~/.cache/albumart/"$metadata".png; then
        rm -f "$tmp"
        echo ~/.cache/albumart/"$metadata".png
    else
        rm -f "$tmp" "$tmp.out"
    fi
fi
