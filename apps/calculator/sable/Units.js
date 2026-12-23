.pragma library

// Units by kind. A unit's `is` is how many of the kind's first one it makes;
// temperature has functions instead.
const KINDS = [
    { id: "length", name: qsTr("Length"), units: [
        ["m", qsTr("meters"), 1], ["km", qsTr("kilometers"), 1000], ["cm", qsTr("centimeters"), 0.01], ["mm", qsTr("millimeters"), 0.001],
        ["mi", qsTr("miles"), 1609.344], ["yd", qsTr("yards"), 0.9144], ["ft", qsTr("feet"), 0.3048], ["in", qsTr("inches"), 0.0254], ["nmi", qsTr("nautical miles"), 1852]] },
    { id: "weight", name: qsTr("Weight"), units: [
        ["kg", qsTr("kilograms"), 1], ["g", qsTr("grams"), 0.001], ["mg", qsTr("milligrams"), 0.000001], ["lb", qsTr("pounds"), 0.45359237],
        ["oz", qsTr("ounces"), 0.028349523125], ["st", qsTr("stones"), 6.35029318], ["t", qsTr("tonnes"), 1000], ["ton", qsTr("US tons"), 907.18474]] },
    { id: "temperature", name: qsTr("Temperature"), units: [
        ["°C", qsTr("Celsius"), v => v, v => v], ["°F", qsTr("Fahrenheit"), v => (v - 32) * 5 / 9, v => v * 9 / 5 + 32], ["K", qsTr("kelvin"), v => v - 273.15, v => v + 273.15]] },
    { id: "volume", name: qsTr("Volume"), units: [
        ["l", qsTr("liters"), 1], ["ml", qsTr("milliliters"), 0.001], ["m³", qsTr("cubic meters"), 1000], ["gal", qsTr("US gallons"), 3.785411784],
        ["qt", qsTr("US quarts"), 0.946352946], ["pt", qsTr("US pints"), 0.473176473], ["cup", qsTr("US cups"), 0.2365882365], ["fl oz", qsTr("US fluid ounces"), 0.0295735295625],
        ["tbsp", qsTr("US tablespoons"), 0.01478676478125], ["tsp", qsTr("US teaspoons"), 0.00492892159375], ["imp gal", qsTr("imperial gallons"), 4.54609], ["imp pt", qsTr("imperial pints"), 0.56826125]] },
    { id: "speed", name: qsTr("Speed"), units: [
        ["km/h", qsTr("kilometers an hour"), 1], ["mph", qsTr("miles an hour"), 1.609344], ["m/s", qsTr("meters a second"), 3.6], ["kn", qsTr("knots"), 1.852], ["ft/s", qsTr("feet a second"), 1.09728]] },
    { id: "area", name: qsTr("Area"), units: [
        ["m²", qsTr("square meters"), 1], ["km²", qsTr("square kilometers"), 1000000], ["ha", qsTr("hectares"), 10000], ["ft²", qsTr("square feet"), 0.09290304],
        ["yd²", qsTr("square yards"), 0.83612736], ["ac", qsTr("acres"), 4046.8564224], ["mi²", qsTr("square miles"), 2589988.110336]] },
    { id: "time", name: qsTr("Time"), units: [
        ["h", qsTr("hours"), 1], ["min", qsTr("minutes"), 1 / 60], ["s", qsTr("seconds"), 1 / 3600], ["ms", qsTr("milliseconds"), 1 / 3600000], ["d", qsTr("days"), 24], ["wk", qsTr("weeks"), 168], ["y", qsTr("years"), 8765.82]] },
    { id: "data", name: qsTr("Data"), units: [
        ["GB", qsTr("gigabytes"), 1], ["MB", qsTr("megabytes"), 0.001], ["kB", qsTr("kilobytes"), 0.000001], ["TB", qsTr("terabytes"), 1000], ["B", qsTr("bytes"), 1e-9],
        ["GiB", qsTr("gibibytes"), 1.073741824], ["MiB", qsTr("mebibytes"), 0.001048576], ["Gbit", qsTr("gigabits"), 0.125], ["Mbit", qsTr("megabits"), 0.000125]] },
    { id: "energy", name: qsTr("Energy"), units: [
        ["kJ", qsTr("kilojoules"), 1], ["J", qsTr("joules"), 0.001], ["kcal", qsTr("kilocalories"), 4.184], ["kWh", qsTr("kilowatt hours"), 3600], ["Wh", qsTr("watt hours"), 3.6], ["BTU", qsTr("British thermal units"), 1.05505585262]] },
    { id: "power", name: qsTr("Power"), units: [
        ["kW", qsTr("kilowatts"), 1], ["W", qsTr("watts"), 0.001], ["hp", qsTr("horsepower"), 0.74569987158227], ["PS", qsTr("metric horsepower"), 0.73549875]] },
    { id: "pressure", name: qsTr("Pressure"), units: [
        ["bar", qsTr("bar"), 1], ["psi", qsTr("pounds a square inch"), 0.0689475729316836], ["kPa", qsTr("kilopascals"), 0.01], ["hPa", qsTr("hectopascals"), 0.001], ["atm", qsTr("atmospheres"), 1.01325], ["mmHg", qsTr("millimeters of mercury"), 0.00133322387415]] },
    { id: "fuel", name: qsTr("Fuel use"), units: [
        ["l/100 km", qsTr("liters for 100 km"), v => v, v => v], ["mpg", qsTr("miles a US gallon"), v => 235.214583333333 / v, v => 235.214583333333 / v],
        ["imp mpg", qsTr("miles an imperial gallon"), v => 282.480936331822 / v, v => 282.480936331822 / v], ["km/l", qsTr("kilometers a liter"), v => 100 / v, v => 100 / v]] },
    { id: "angle", name: qsTr("Angle"), units: [
        ["°", qsTr("degrees"), 1], ["rad", qsTr("radians"), 57.29577951308232], ["′", qsTr("minutes of arc"), 1 / 60], ["turn", qsTr("turns"), 360]] }
];

function kind(id) {
    return KINDS.find(k => k.id === id) || KINDS[0];
}

function convert(value, from, to) {
    if (from[0] === to[0])
        return value;
    const base = typeof from[2] === "function" ? from[2](value) : value * from[2];
    return typeof to[2] === "function" ? to[3](base) : base / to[2];
}
