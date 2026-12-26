.pragma library

const icons = {
    location: "place", camera: "camera", microphone: "microphone", contacts: "people", calendar: "calendar",
    storage: "folder", notifications: "bell", telephony: "call", sms: "message", bluetooth: "bluetooth",
    sensors: "gestures", network: "world", alarms: "alarm", "secret-service": "key"
};

// What the permission's switch does not stop yet in SableOS's own apps
// (docs/PERMISSION_GUIDE.md: "Disclosure only").
const shownOnly = ["microphone", "notifications"];

function icon(permission) {
    return icons[permission] || "access";
}
