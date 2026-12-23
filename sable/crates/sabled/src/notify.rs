//! Notifications, which open the app they are from.

use std::collections::HashMap;

use zbus::Variant;

use crate::Fault;

pub async fn show(app: &str, category: &str, title: &str, body: &str) -> Result<(), Fault> {
    let hints = HashMap::from([
        ("category", Variant::from(category)),
        ("desktop-entry", Variant::from(app)),
        ("urgency", Variant::U8(1)),
    ]);
    marathon_rt::io::session_bus()
        .await?
        .call_method(
            Some("org.freedesktop.Notifications"),
            "/org/freedesktop/Notifications",
            Some("org.freedesktop.Notifications"),
            "Notify",
            &(
                app,
                0u32,
                format!("file:///usr/share/marathon-apps/{app}/assets/icon.svg"),
                title,
                body,
                Vec::<&str>::new(),
                hints,
                -1i32,
            ),
        )
        .await?;
    Ok(())
}
