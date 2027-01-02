pragma Singleton
import QtQml
import MarathonOS.Shell

QtObject {
    property var instances: ({})

    function register(appId, instance) {
        instances[appId] = instance;
        Tasks.registerApp(appId, {});
    }

    function unregister(appId) {
        delete instances[appId];
        Tasks.unregisterApp(appId);
    }

    function get(appId) {
        return instances[appId] || null;
    }
}
