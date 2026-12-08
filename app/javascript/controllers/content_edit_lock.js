const leases = new Map()

// Keep the Web Lock across a same-document editor replacement (e.g. Turbo
// rendering a validation error). Genuine departures release it after disconnect.
export function acquireContentEditLock(key, element) {
  if (!window.isSecureContext || typeof navigator.locks?.request !== "function") {
    return { ready: Promise.resolve(true), release() {}, disconnect() {} }
  }

  const previous = leases.get(key)
  if (previous) {
    if (previous.element.isConnected && previous.releaseTimer === null) {
      return { ready: Promise.resolve(false), release() {}, disconnect() {} }
    }
    return attach(previous, element)
  }

  let unlock
  let resolveReady
  const entry = {
    ready: new Promise(resolve => { resolveReady = resolve }),
    releaseTimer: null,
    release() {
      clearTimeout(entry.releaseTimer)
      if (leases.get(key) === entry) leases.delete(key)
      resolveReady(false)
      unlock?.()
    }
  }

  leases.set(key, entry)
  navigator.locks.request(key, { ifAvailable: true }, lock => {
    if (!lock || leases.get(key) !== entry) {
      entry.release()
      return
    }

    return new Promise(resolve => {
      unlock = resolve
      resolveReady(true)
    })
  }).catch(() => {
    // The browser can expose the API but deny its use in this context.
    if (leases.get(key) === entry) resolveReady(true)
  })
  return attach(entry, element)
}

function attach(entry, element) {
  clearTimeout(entry.releaseTimer)
  entry.releaseTimer = null
  entry.element = element
  const lease = {
    ready: entry.ready,
    release() {
      if (entry.lease === lease) entry.release()
    },
    disconnect() {
      if (entry.lease === lease) entry.releaseTimer = setTimeout(entry.release, 0)
    }
  }
  entry.lease = lease
  return lease
}
