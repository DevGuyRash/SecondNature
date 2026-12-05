# Second Nature 0.18.1

- **Reloading practice no longer drops the faster method.** After about a minute of filling and emptying a magazine it could wrongly decide that taking the magazine out and putting it in again paid more, and then stay on that. It now compares the two by the same measure and keeps filling and emptying while that earns more.
- **Taking the magazine out and in again does more per batch on a server.** It used to do one turn and then pause for other actions; it now does five turns before each pause.
