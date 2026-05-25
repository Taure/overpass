# overpass

Earth-observation tasking pipeline on BEAM. Takes a natural-language tasking
request, runs it as a supervised pipeline against the free Copernicus APIs,
and escalates results to a human.

See [PLAN.md](PLAN.md) for the architecture and build phases.

## Quick start

```sh
rebar3 shell
```

You should see the four top-level processes announce themselves:

```
NOTICE [overpass] started component=tasking_registry
NOTICE [overpass] started component=job_supervisor
NOTICE [overpass] started component=escalation_manager
NOTICE [overpass] started component=scheduler
```

## License

MIT
