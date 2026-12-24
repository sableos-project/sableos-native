//! What a car and a phone say over Bluetooth before wireless Android Auto.
//!
//! A message is its length and its kind, two bytes each with the high one
//! first, then a protocol buffer. The car says where it waits for the phone,
//! the phone asks for its Wi-Fi, the car names it, and the phone reports that
//! it has joined. All that follows goes over that Wi-Fi.

use std::net::{Ipv4Addr, SocketAddrV4};

use futures_lite::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

use crate::Fault;

/// Where Android Auto listens in a car that does not say.
const USUAL_PORT: u16 = 5288;
const START: u16 = 1;
const ASK_NETWORK: u16 = 2;
const NETWORK: u16 = 3;
const CONNECTED: u16 = 6;
const STARTED: u16 = 7;
/// A car that sends anything else, such as a newer one's version, is not
/// answered on it.
const MOST_OTHERS: usize = 16;

#[derive(Debug, PartialEq, Eq)]
pub struct Network {
    pub ssid: Vec<u8>,
    pub key: String,
    pub bssid: String,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Car {
    pub address: SocketAddrV4,
    pub network: Network,
}

enum Value<'a> {
    Number(u64),
    Bytes(&'a [u8]),
}

fn varint(bytes: &mut &[u8]) -> Option<u64> {
    let mut number = 0u64;
    for shift in (0..64).step_by(7) {
        let (&byte, rest) = bytes.split_first()?;
        *bytes = rest;
        number |= u64::from(byte & 0x7f) << shift;
        if byte & 0x80 == 0 {
            return Some(number);
        }
    }
    None
}

fn take<'a>(bytes: &mut &'a [u8], count: usize) -> Option<&'a [u8]> {
    let (taken, rest) = bytes.split_at_checked(count)?;
    *bytes = rest;
    Some(taken)
}

/// A protocol buffer's fields by number, or none if it is cut short.
fn fields(mut bytes: &[u8]) -> Option<Vec<(u64, Value<'_>)>> {
    let mut all = Vec::new();
    while !bytes.is_empty() {
        let key = varint(&mut bytes)?;
        let value = match key & 7 {
            0 => Value::Number(varint(&mut bytes)?),
            1 => Value::Bytes(take(&mut bytes, 8)?),
            2 => {
                let length = usize::try_from(varint(&mut bytes)?).ok()?;
                Value::Bytes(take(&mut bytes, length)?)
            }
            5 => Value::Bytes(take(&mut bytes, 4)?),
            _ => return None,
        };
        all.push((key >> 3, value));
    }
    Some(all)
}

fn text(bytes: &[u8]) -> Result<String, Fault> {
    Ok(std::str::from_utf8(bytes)?.to_owned())
}

fn address(body: &[u8]) -> Result<SocketAddrV4, Fault> {
    let (mut ip, mut port) = (None, USUAL_PORT);
    for field in fields(body).ok_or("the car's address is cut short")? {
        match field {
            (1, Value::Bytes(bytes)) => ip = Some(text(bytes)?.parse::<Ipv4Addr>()?),
            (2, Value::Number(number)) => port = u16::try_from(number)?,
            _ => {}
        }
    }
    Ok(SocketAddrV4::new(
        ip.ok_or("the car gave no address")?,
        port,
    ))
}

fn network(body: &[u8]) -> Result<Network, Fault> {
    let mut network = Network {
        ssid: Vec::new(),
        key: String::new(),
        bssid: String::new(),
    };
    for field in fields(body).ok_or("the car's Wi-Fi is cut short")? {
        match field {
            (1, Value::Bytes(bytes)) => bytes.clone_into(&mut network.ssid),
            (2, Value::Bytes(bytes)) => network.key = text(bytes)?,
            (3, Value::Bytes(bytes)) => network.bssid = text(bytes)?,
            _ => {}
        }
    }
    if network.ssid.is_empty() || network.ssid.len() > 32 {
        return Err("the car's Wi-Fi has no name".into());
    }
    Ok(network)
}

async fn hear(car: &mut (impl AsyncRead + Unpin)) -> Result<(u16, Vec<u8>), Fault> {
    let mut head = [0; 4];
    car.read_exact(&mut head).await?;
    let [a, b, c, d] = head;
    let mut body = vec![0; usize::from(u16::from_be_bytes([a, b]))];
    car.read_exact(&mut body).await?;
    Ok((u16::from_be_bytes([c, d]), body))
}

async fn say(car: &mut (impl AsyncWrite + Unpin), kind: u16, body: &[u8]) -> Result<(), Fault> {
    let mut message = u16::try_from(body.len())?.to_be_bytes().to_vec();
    message.extend(kind.to_be_bytes());
    message.extend(body);
    car.write_all(&message).await?;
    car.flush().await?;
    Ok(())
}

/// Hears where the car waits, and its Wi-Fi.
pub async fn meet(car: &mut (impl AsyncRead + AsyncWrite + Unpin)) -> Result<Car, Fault> {
    let mut at = None;
    for _ in 0..MOST_OTHERS {
        let (kind, body) = hear(car).await?;
        match (kind, at) {
            (START, _) => {
                at = Some(address(&body)?);
                say(car, ASK_NETWORK, &[]).await?;
            }
            (NETWORK, Some(address)) => {
                let network = network(&body)?;
                return Ok(Car { address, network });
            }
            _ => marathon_rt::log::warn(
                "car",
                format_args!("message {kind}, {} bytes, not answered", body.len()),
            ),
        }
    }
    Err("the car did not name its Wi-Fi".into())
}

/// Tells the car that the phone is on its Wi-Fi.
pub async fn joined(car: &mut (impl AsyncWrite + Unpin), at: SocketAddrV4) -> Result<(), Fault> {
    let ip = at.ip().to_string();
    let mut body = vec![1 << 3 | 2, u8::try_from(ip.len())?];
    body.extend(ip.as_bytes());
    body.push(2 << 3);
    let mut port = at.port();
    while port > 0x7f {
        body.push(u8::try_from(port & 0x7f)? | 0x80);
        port >>= 7;
    }
    body.push(u8::try_from(port)?);
    // Status 0, success.
    body.extend([3 << 3, 0]);
    say(car, STARTED, &body).await?;
    say(car, CONNECTED, &[1 << 3, 0]).await
}

/// The car's side, for tests.
#[cfg(test)]
pub mod pretend {
    use super::{fields, hear, say, Value};
    use crate::Fault;
    use futures_lite::io::{AsyncRead, AsyncWrite};
    use std::net::SocketAddrV4;

    fn put(body: &mut Vec<u8>, number: u8, text: &str) -> Result<(), Fault> {
        body.extend([number << 3 | 2, u8::try_from(text.len())?]);
        body.extend(text.as_bytes());
        Ok(())
    }

    /// Says what a car says, and returns once the phone is on its Wi-Fi.
    pub async fn car(
        phone: &mut (impl AsyncRead + AsyncWrite + Unpin),
        at: SocketAddrV4,
    ) -> Result<(), Fault> {
        let mut start = Vec::new();
        put(&mut start, 1, &at.ip().to_string())?;
        start.push(2 << 3);
        let port = at.port();
        start.extend([
            u8::try_from(port & 0x7f)? | 0x80,
            u8::try_from(port >> 7 & 0x7f)? | 0x80,
            u8::try_from(port >> 14)?,
        ]);
        // A kind that this phone does not know.
        say(phone, 4, &[8, 1]).await?;
        say(phone, 1, &start).await?;
        assert_eq!(hear(phone).await?, (2, Vec::new()));
        let mut network = Vec::new();
        put(&mut network, 1, "Pretend car")?;
        put(&mut network, 2, "not a secret")?;
        put(&mut network, 3, "02:00:00:00:00:01")?;
        network.extend([4 << 3, 8, 5 << 3, 1]);
        say(phone, 3, &network).await?;
        let (kind, body) = hear(phone).await?;
        assert_eq!(kind, 7);
        let said = fields(&body).ok_or("cut short")?;
        assert!(
            matches!(said.as_slice(), [(1, Value::Bytes(ip)), (2, Value::Number(p)), (3, Value::Number(0))]
            if *ip == at.ip().to_string().as_bytes() && *p == u64::from(port))
        );
        assert_eq!(hear(phone).await?, (6, vec![8, 0]));
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use async_io::{block_on, Async};
    use std::os::unix::net::UnixStream;

    #[test]
    fn a_car_and_the_phone_meet() -> Result<(), Fault> {
        let (car, phone) = UnixStream::pair()?;
        let (mut car, mut phone) = (Async::new(car)?, Async::new(phone)?);
        let at = SocketAddrV4::new(Ipv4Addr::new(192, 168, 50, 1), 30515);
        block_on(futures_lite::future::try_zip(
            pretend::car(&mut car, at),
            async {
                let met = meet(&mut phone).await?;
                assert_eq!(met.address, at);
                assert_eq!(met.network.ssid, b"Pretend car");
                assert_eq!(met.network.key, "not a secret");
                assert_eq!(met.network.bssid, "02:00:00:00:00:01");
                joined(&mut phone, at).await
            },
        ))?;
        Ok(())
    }

    #[test]
    fn what_is_cut_short_is_refused() {
        assert!(address(&[10, 200, 1]).is_err());
        assert!(address(&[]).is_err());
        assert!(address(b"\x0a\x03car").is_err());
        assert!(network(&[10, 0]).is_err());
        assert!(fields(&[0xff; 12]).is_none());
        assert_eq!(
            address(b"\x0a\x0810.0.0.1").ok().map(|a| a.port()),
            Some(USUAL_PORT)
        );
    }
}
