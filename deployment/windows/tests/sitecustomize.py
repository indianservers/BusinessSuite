"""Block non-loopback Python network traffic during the offline smoke test."""
import ipaddress
import socket


def verify(host):
    if host in (None, "localhost"):
        return
    try:
        if ipaddress.ip_address(host).is_loopback:
            return
    except ValueError:
        pass
    raise OSError(f"Offline smoke test blocked network access to {host}")


def guard(method):
    def call(sock, address, *args, **kwargs):
        if isinstance(address, tuple):
            verify(address[0])
        return method(sock, address, *args, **kwargs)
    return call


lookup = socket.getaddrinfo


def local_lookup(host, *args, **kwargs):
    verify(host)
    return lookup(host, *args, **kwargs)


socket.getaddrinfo = local_lookup
socket.socket.connect = guard(socket.socket.connect)
socket.socket.connect_ex = guard(socket.socket.connect_ex)
