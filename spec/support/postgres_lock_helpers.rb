require "timeout"

module PostgresLockHelpers
  def wait_for_blocked_connection(waiter:, blocker: nil)
    blockers = "pg_blocking_pids(#{Integer(waiter)})"
    waiting = blocker ? "SELECT #{Integer(blocker)} = ANY(#{blockers})" : "SELECT cardinality(#{blockers}) > 0"
    User.uncached do
      User.connection_pool.with_connection do |connection|
        Timeout.timeout(15) do
          until connection.select_value(waiting)
            Thread.pass
          end
        end
      end
    end
  end
end
