# Plan

## What it is

A Mac app for two friends. You throw a note off your screen and it flies onto theirs.

## First version

- Write a short note, watch it fold, grab the plane and throw it.
- A weak throw drops on your own desktop. A good throw leaves the screen.
- It lands on your friend's desktop. They click to unfold it.
- If the friend is offline, the plane waits up to 7 days.
- Friends are added with a one-time invite. Strangers cannot send anything.

## Not in the first version

Drawing on the paper, groups, pictures, phones, Windows and Linux.

## Choices

- Mac app in Swift, SwiftUI and AppKit, as a Swift package.
- The plane flies in a transparent window that lets clicks through everywhere except on the plane.
- A small TypeScript relay on Cloudflare Workers passes notes along. Until hosting is approved it runs only on 127.0.0.1.

## Safety rules

- Notes are encrypted on the sender's Mac and opened on the friend's. The relay never sees the text.
- Use Apple CryptoKit. No home-made cryptography.
- Private keys stay in the Mac's Keychain.
- The invite carries a long random secret, works once and expires.
- The relay limits size, number and waiting time, and deletes a note once it is delivered.
- Note text, keys and invites never appear in logs.

## Order

1. Throw a plane on one Mac
2. Choose the look
3. Invites and encryption
4. Relay
5. Two apps talking
6. Quiet time and removing a friend
7. App to install
