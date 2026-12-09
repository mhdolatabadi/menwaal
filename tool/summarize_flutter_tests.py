"""Print bounded failure details while preserving the full JSON test artifact."""
import collections
import json
import sys


def annotate_failure(name, detail):
    # Workflow command data must escape '%' before CR/LF. Keep exactly the
    # same bounded synthetic-test diagnostics that are already printed below.
    message = f"{name}\n{str(detail)[:6000]}"
    message = message.replace('%', '%25').replace('\r', '%0D').replace('\n', '%0A')
    print(f"::error title=Flutter test failure::{message}")


def summarize(lines):
    names = {}
    errors = collections.Counter()
    details = collections.Counter()
    for line in lines:
        try:
            event = json.loads(line)
        except json.JSONDecodeError:
            print(line.rstrip()[:2000])
            continue
        kind = event.get('type')
        if kind == 'testStart':
            names[event['test']['id']] = event['test']['name']
        elif kind == 'print' and 'EXCEPTION CAUGHT' in event.get('message', ''):
            test_id = event.get('testID')
            if details[test_id] < 2:
                print(f"DETAIL: {names.get(test_id, test_id)}")
                print(event['message'][:6000])
                if details[test_id] == 0:
                    annotate_failure(names.get(test_id, test_id), event['message'])
            details[test_id] += 1
        elif kind == 'error':
            test_id = event.get('testID')
            errors[test_id] += 1
            if errors[test_id] <= 2:
                print(f"FAILED: {names.get(test_id, test_id)}")
                print(str(event.get('error', ''))[:6000])
                print(str(event.get('stackTrace', ''))[:2000])
                if errors[test_id] == 1 and not details[test_id]:
                    annotate_failure(names.get(test_id, test_id), event.get('error', ''))
        elif kind == 'done':
            print(f"Flutter tests success: {event.get('success')}")
    for test_id, count in errors.items():
        print(f"{names.get(test_id, test_id)}: {count} error event(s)")


if __name__ == '__main__':
    with open(sys.argv[1], encoding='utf-8') as source:
        summarize(source)
