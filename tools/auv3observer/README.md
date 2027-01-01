# AUv3 parameter observer regression

Run `sh tools/auv3observer/check.sh` to build the production mailbox against Swift Atomics and exercise concurrent publication and draining, overflow, touch order, and retired trees. The source checks guard callback boundaries. Device diagnostics and native compilation are separate; neither proves third-party AU behaviour on physical hardware.
