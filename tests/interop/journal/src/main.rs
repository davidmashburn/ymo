use std::{env, process::Command};
use yrs::updates::decoder::Decode;
use yrs::{ClientID, Doc, GetString, Options, ReadTxn, StateVector, Text, Transact, Update};

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}
fn bytes(s: &str) -> Vec<u8> {
    assert_eq!(s.len() % 2, 0);
    s.as_bytes()
        .chunks_exact(2)
        .map(|p| u8::from_str_radix(std::str::from_utf8(p).unwrap(), 16).unwrap())
        .collect()
}
fn mojo(args: &[&str]) -> Vec<Vec<u8>> {
    let out = Command::new(env::args_os().nth(1).expect("driver path"))
        .args(args)
        .output()
        .unwrap();
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    String::from_utf8(out.stdout)
        .unwrap()
        .lines()
        .map(bytes)
        .collect()
}
fn receive(doc: &Doc, packet: &[u8]) {
    doc.transact_mut()
        .apply_update(Update::decode_v1(packet).unwrap())
        .unwrap();
}
fn check(records: &[Vec<u8>], count: usize, expected: &str) {
    assert_eq!(records.len(), count + 5);
    let doc = Doc::new();
    let text = doc.get_or_insert_text("text");
    let mut seed_vector = StateVector::default();
    for (i, packet) in records[..count].iter().enumerate() {
        receive(&doc, packet);
        receive(&doc, packet); // idempotent journal relays
        if count == 2 && i == 0 {
            seed_vector = doc.transact().state_vector();
        }
    }
    assert_eq!(text.get_string(&doc.transact()), expected);
    if count == 2 {
        assert_eq!(
            seed_vector,
            doc.transact().state_vector(),
            "delete-only clock"
        );
    }
    let reader = Doc::new();
    let restored = reader.get_or_insert_text("text");
    receive(&reader, &records[count]);
    let vector = StateVector::decode_v1(&records[count + 1]).unwrap();
    assert_eq!(doc.transact().state_vector(), vector);
    assert_eq!(reader.transact().state_vector(), vector);
    assert_eq!(restored.get_string(&reader.transact()), expected);
    for peer in [&doc, &reader] {
        receive(peer, &records[count + 2]);
    }
    let after = Doc::new();
    let after_text = after.get_or_insert_text("text");
    receive(&after, &records[count + 3]);
    let next_vector = StateVector::decode_v1(&records[count + 4]).unwrap();
    for (peer, value) in [
        (&doc, text.get_string(&doc.transact())),
        (&reader, restored.get_string(&reader.transact())),
        (&after, after_text.get_string(&after.transact())),
    ] {
        assert_eq!(value, format!("{expected}!"));
        assert_eq!(peer.transact().state_vector(), next_vector);
    }
}
fn main() {
    let dir = env::args().nth(2).expect("scratch directory");
    let local = format!("{dir}/local.db");
    mojo(&[&local, "local"]);
    check(&mojo(&[&local, "recover", "ad"]), 2, "ad");
    let mut options = Options::with_client_id(ClientID::new(88));
    options.skip_gc = true;
    let source = Doc::with_options(options);
    let text = source.get_or_insert_text("text");
    text.insert(&mut source.transact_mut(), 0, "uv");
    let seed = source
        .transact()
        .encode_state_as_update_v1(&StateVector::default());
    let vector = source.transact().state_vector();
    text.insert(&mut source.transact_mut(), 2, "w");
    let suffix = source.transact().encode_state_as_update_v1(&vector);
    let vector = source.transact().state_vector();
    text.remove_range(&mut source.transact_mut(), 1, 1);
    let delete = source.transact().encode_state_as_update_v1(&vector);
    let remote = format!("{dir}/remote.db");
    mojo(&[&remote, "remote", &hex(&seed), &hex(&suffix), &hex(&delete)]);
    let records = mojo(&[&remote, "recover", "uw"]);
    assert_eq!(&records[..3], &[suffix, delete, seed]);
    check(&records, 3, "uw");
    println!("PASS Yrs 0.28.2: SQLite journal delete-only, missing dependency, cached/full reopen, next edit, duplicate relay and state vectors");
}
