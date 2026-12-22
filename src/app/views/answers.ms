import {
	HostCall,
	HostPromise,
	RaiserValue,
	boxString,
	hostPromise,
	hostPromiseValue,
	hostString,
	rejectHostPromise,
	resolveHostPromise,
} from "msc/embed/index";
import { SurfaceValue } from "../../surface/contract";

export function wrapped<T>(value: T): string {
	const w: SurfaceValue<T> = { value: value };
	return JSON.stringify(w);
}

export function answerNow<T>(call: HostCall, value: T): RaiserValue {
	return boxString(call, wrapped(value));
}

export function resolveWith<T>(promise: HostPromise, value: T): void {
	resolveHostPromise(promise, hostString(wrapped(value)));
}

export function settle<T>(
	promise: HostPromise,
	result: Result<T, string>,
): void {
	if (result.ok) {
		resolveWith(promise, result.value);
	} else {
		rejectHostPromise(promise, result.error);
	}
}

export function settled<T>(
	call: HostCall,
	result: Result<T, string>,
): RaiserValue {
	const promise = hostPromise(call);
	settle(promise, result);
	return hostPromiseValue(promise);
}
