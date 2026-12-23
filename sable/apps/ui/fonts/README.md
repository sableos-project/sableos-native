# SableIcons.ttf

The icons of `../Look.js`, taken from `sable/shell/fonts/Phosphor-Light.ttf`
(MIT, `sable/shell/fonts/Phosphor-LICENSE`). After adding a glyph there, make
it again with fonttools, from the repository's root:

    pyftsubset sable/shell/fonts/Phosphor-Light.ttf --output-file=sable/apps/ui/fonts/SableIcons.ttf \
        --unicodes="$(grep -o 'uE[0-9A-F]*' sable/apps/ui/Look.js | sed 's/^u//' | paste -sd,)" --layout-features='' --name-IDs=''

Then name its family "Sable Icons", as two fonts of one name in an app would
answer for each other.
