import assert from 'node:assert/strict';
import test from 'node:test';
import { createRunFlight } from '../src/runFlight.js';

test('runFlight rejects a second begin while the first flight is held', () => {
  const flight = createRunFlight();
  assert.equal(flight.tryBegin(), true);
  assert.equal(flight.isBusy(), true);
  assert.equal(flight.tryBegin(), false);
  flight.end();
  assert.equal(flight.isBusy(), false);
  assert.equal(flight.tryBegin(), true);
  flight.end();
});
