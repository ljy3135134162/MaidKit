import 'dart:io';

const canRetryDnsLookup = true;

bool isDnsLookupFailure(Object error) =>
    error is SocketException && error.message.startsWith('Failed host lookup:');
