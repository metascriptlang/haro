import { exists } from "std/fs";
import { bindUnix, close as closeFd, createUnixSocket } from "std/net";
import { ConnectError, connectToTcp, connectToUnix } from "./dial";
import { ListenError, Listener, listenTcp, listenUnix } from "./listen";
import { peerAddress } from "./peer";
import {
	Sink,
	cleanUp,
	collect,
	dialed,
	echoing,
	freshPath,
	until,
} from "./rig";
import { socketPath } from "./socketPath";

test "the socket path is the user's own runtime directory" {
	const path = socketPath();
	assert path.endsWith("/haro.sock");
	const dir = path.slice(0, path.lastIndexOf("/"));
	const leaf = dir.slice(dir.lastIndexOf("/") + 1);
	assert leaf == "haro" || leaf.startsWith("haro-");
}

test "a socket file left by a dead server is replaced" {
	const path = freshPath();
	const first = listenUnix(path, echoing());
	assert first.ok;
	first.value.close();
	const dead = createUnixSocket();
	assert bindUnix(dead, path) == 0;
	closeFd(dead);
	assert exists(path);
	const listener = listenUnix(path, echoing());
	assert listener.ok;
	const client = await dialed(path);
	const sink = new Sink();
	collect(client, sink, true);
	assert client.send("again".asBytes().slice(0));
	assert await until((): boolean => sink.text == "again");
	client.close();
	listener.value.close();
	cleanUp(path);
}

test "a second server finds the first running and leaves it serving" {
	const path = freshPath();
	const first = listenUnix(path, echoing());
	assert first.ok;
	const second = listenUnix(path, echoing());
	assert !second.ok;
	assert second.error == ListenError.AlreadyRunning;
	const client = await dialed(path);
	const sink = new Sink();
	collect(client, sink, true);
	assert client.send("still".asBytes().slice(0));
	assert await until((): boolean => sink.text == "still");
	client.close();
	first.value.close();
	cleanUp(path);
}

test "a client of a path nobody serves fails instead of waiting" {
	const got = await connectToUnix(freshPath(), 2000);
	assert !got.ok;
	assert got.error == ConnectError.Failed;
}

test "a tcp client on loopback echoes through the listener and names its peer" {
	let port: int32 = 41000 + ((Date.now() % 20000) as int32);
	let listener: Listener | null = null;
	for (let tries: int32 = 0; tries < 50 && listener === null; tries++) {
		const got = listenTcp("127.0.0.1", port, echoing());
		if (got.ok) { listener = got.value; } else { port += 1; }
	}
	assert listener !== null;
	const got = await connectToTcp("127.0.0.1", port, 2000);
	assert got.ok;
	const client = got.value;
	when (!windows) {
		const remote = peerAddress(client.fd);
		assert remote == `127.0.0.1:${port}`, remote ?? "<none>";
	}
	const sink = new Sink();
	collect(client, sink, true);
	assert client.send("over tcp".asBytes().slice(0));
	assert await until((): boolean => sink.text == "over tcp");
	client.close();
	listener!.close();
}
