// Test-only Rust peer. The Mojo driver replays each offline history from scratch.
use std::{env, process::Command};
use yrs::updates::decoder::Decode;
use yrs::{
    ClientID, Doc, GetString, OffsetKind, Options, ReadTxn, StateVector, Text, Transact, Update,
};

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}
fn bytes(s: &str) -> Vec<u8> {
    s.as_bytes()
        .chunks_exact(2)
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap())
        .collect()
}
fn mojo(args: &str) -> Vec<Vec<u8>> {
    let output = Command::new(env::args_os().nth(1).expect("Mojo driver path"))
        .args(args.split_whitespace())
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8(output.stdout)
        .unwrap()
        .lines()
        .map(bytes)
        .collect()
}

#[derive(Clone, Copy)]
enum Wire {
    V1,
    V2,
}
use Wire::*;
impl Wire {
    fn send(self, doc: &Doc, from: &StateVector) -> String {
        let txn = doc.transact();
        hex(&match self {
            V1 => txn.encode_state_as_update_v1(from),
            V2 => txn.encode_state_as_update_v2(from),
        })
    }
    fn receive(self, doc: &Doc, packet: &[u8]) {
        let update = match self {
            V1 => Update::decode_v1(packet),
            V2 => Update::decode_v2(packet),
        }
        .unwrap();
        doc.transact_mut().apply_update(update).unwrap();
    }
    fn diff(self) -> &'static str {
        match self {
            V1 => "diff",
            V2 => "diff-v2",
        }
    }
    fn apply(self) -> &'static str {
        match self {
            V1 => "apply",
            V2 => "apply-v2",
        }
    }
}

fn exchange(left: Wire, right: Wire, reverse: bool) {
    let mut options = Options::with_client_id(ClientID::new(52));
    options.offset_kind = OffsetKind::Utf16;
    let peer = Doc::with_options(options);
    let text = peer.get_or_insert_text("text");
    let init = format!("new 41 insert 0 0 {}", hex("a🙂bc".as_bytes()));
    let seed = mojo(&format!("{init} update 0 vector 0"));
    V1.receive(&peer, &seed[0]);
    let base = StateVector::decode_v1(&seed[1]).unwrap();
    assert_eq!(peer.transact().state_vector(), base);
    assert_eq!(text.get_string(&peer.transact()), "a🙂bc");

    // Concurrent replacements at a UTF-16 boundary, then dependent suffixes.
    let first = format!("{init} delete 0 3 1 insert 0 3 4c");
    let a = mojo(&format!(
        "{first} {} 0 {} vector 0",
        left.diff(),
        hex(&seed[1])
    ));
    let offline = format!("{first} insert 0 4 21");
    let b = mojo(&format!("{offline} {} 0 {}", left.diff(), hex(&a[1])));
    text.remove_range(&mut peer.transact_mut(), 3, 1);
    text.insert(&mut peer.transact_mut(), 3, "R");
    let x = right.send(&peer, &base);
    let next = peer.transact().state_vector();
    text.insert(&mut peer.transact_mut(), 4, "?");
    let y = right.send(&peer, &next);
    let (one, two, remote_one, remote_two) = if reverse {
        (&b[0], &a[0], y, x)
    } else {
        (&a[0], &b[0], x, y)
    };
    for packet in [one, one, two, two] {
        left.receive(&peer, packet);
    }
    let apply = right.apply();
    let mut received = offline;
    for packet in [&remote_one, &remote_one, &remote_two, &remote_two] {
        received.push_str(&format!(" {apply} 0 {packet}"));
    }
    let result = mojo(&format!("{received} text 0 vector 0 update-v2 0"));
    let actual = String::from_utf8(result[0].clone()).unwrap();
    assert_eq!(actual, "a🙂L!R?c");
    assert_eq!(actual, text.get_string(&peer.transact()));
    assert_eq!(
        StateVector::decode_v1(&result[1]).unwrap(),
        peer.transact().state_vector()
    );
    // A third reader must recover the same state from a full Mojo v2 relay.
    let reader = Doc::new();
    let restored = reader.get_or_insert_text("text");
    V2.receive(&reader, &result[2]);
    assert_eq!(actual, restored.get_string(&reader.transact()));
    assert_eq!(
        reader.transact().state_vector(),
        peer.transact().state_vector()
    );
}

fn main() {
    for left in [V1, V2] {
        for right in [V1, V2] {
            for reverse in [false, true] {
                exchange(left, right, reverse);
            }
        }
    }
    println!("Yrs 0.28.2 matched 8 bidirectional exchanges and v2 relays");
}
