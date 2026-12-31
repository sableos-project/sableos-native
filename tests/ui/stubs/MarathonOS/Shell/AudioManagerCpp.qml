pragma Singleton
import QtQml

QtObject {
    property bool ringing: false
    property string output: ""
    function playRingtoneFor(tone) {
        playRingtone();
    }
    function playRingtone() {
        ringing = true;
    }
    function stopRingtone() {
        ringing = false;
    }
    function playAlarmSound() {
    }
    property int alertsPlayed: 0
    function playAlertSound(sound) {
        playNotificationSound();
    }
    function playNotificationSound() {
        alertsPlayed++;
    }
    function buzzes(call) {
        return true;
    }
}
