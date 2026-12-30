# Minecraft Network Hackathon · network troubleshooting on AWS

A complete kit for a network troubleshooting hackathon, created by [Craftech](https://craftech.io) for its internal
networking workshop. The scenario is a fictional customer that runs a network of Minecraft servers on AWS. Each team
gets a scaled-down copy of that infrastructure with failures planted one at a time, and every problem they find is an
achievement. Minecraft is the set: the failures are all about **networking** (DNS, ports, firewalls, routing, UDP,
load balancers).

[![Hackathon video (2 min)](https://img.youtube.com/vi/4azsFanH5gA/maxresdefault.jpg)](https://youtu.be/4azsFanH5gA)

🎬 **[Watch the 2-minute video](https://youtu.be/4azsFanH5gA)**

<!-- ARTICLE: link to the article -->

> **Spoilers.** This repository includes the failures and their solutions
> ([`docs/03-fallas-hackaton.md`](docs/03-fallas-hackaton.md), the hints in
> [`docs/07-guion-evento.md`](docs/07-guion-evento.md) and the code that plants the failures). If you're going to play,
> don't read them.

> **Language.** This README is in English. The rest of the documentation, the code comments and the in-game texts
> are in Spanish.

## Who it's for

- **Organizers** who want to run the hackathon for their team. You need an isolated AWS account, your own subdomain
  and someone comfortable operating Terraform and Kubernetes.
- **Participants** with little or no networking experience. No Minecraft knowledge needed: players join with Java or
  Bedrock Edition, without an account (`online-mode` off).

The first edition was a 3-hour, in-person event with 4 teams (rehearsed with 5).

## What you learn

The workshop covers TCP/IP, DNS, HTTP, ports and ping/telnet, and wraps up with slides
([`presentacion/`](presentacion/)). Every failure leads to at least one of those topics: DNS resolution and SRV
records, security groups, stateless NACLs and rule order, TCP versus UDP, route tables and NAT, load balancer target
ports, host-based ALB rules, and how to troubleshoot with `dig`, `nc`, `curl`, `kubectl`, VPC Flow Logs and Grafana.

Game design rules:

- No concept is explained before it's been tried: command first, then the question, and only then the name.
- Whoever has the most experience stays off the keyboard and guides someone else (roles rotate).
- The fastest team to fix everything wins, and then has to explain it all, including the message to the customer.

## How it's played

- One failure at a time per team: 8 failures, in a random order per team. The next one is planted once the previous
  one is fixed and the team has sent the customer its explanation.
- The **validator** checks the cause of each failure about every 15 seconds, awards points and plants the next one. A
  fix counts as soon as the validator sees it working. A shortcut has to hold for a minute and scores half.
- The **customer channel** (`cliente.html` for each team): a simulated customer writes based on the symptoms its
  probes see, and teams reply there for the jury. Each team's link is signed.
- The **scoreboard** for the projector shows how much each team's outage has cost so far (US$ 15 per minute), points
  and a health bar.

The run sheet for the day (roles, schedule, hints and what to do if something goes wrong) is in
[`docs/07-guion-evento.md`](docs/07-guion-evento.md).

## Architecture

Each team has its own complete service: one **EKS Auto Mode** cluster per team, in its own VPC, all in the same
account. How a player gets in and what the components are:

![Each team's service architecture](docs/img/arquitectura-servicio.png)

What [`infra/`](infra/) deploys for each team, with the network, Availability Zones and nodes:

![Each team's infrastructure on AWS](docs/img/arquitectura-equipo-eks.png)

Summary per team (details in [`infra/README.md`](infra/README.md)):

| Component | Role |
| --- | --- |
| Route 53 | One zone for the whole hackathon and, per team, `play.<team>` (NLB), `mapa.<team>` (ALB) and the SRV record `_minecraft._tcp.<team>` |
| VPC `10.60.0.0/16` | Two AZs; public subnets (NAT and load balancers), private subnets (nodes and pods, with their own NACL), intra subnets (control plane) and data subnets (no internet). Flow Logs to CloudWatch |
| NLB | Game entry point: TCP 25565 (Java) and UDP 19132 (Bedrock), straight to the proxy pod IPs |
| ALB | Web map (BlueMap), Grafana and Plan, with host-based rules and HTTPS with an ACM certificate |
| EKS Auto Mode 1.36 | AWS runs the nodes, pod networking, CoreDNS, the EBS driver and load balancer registration |
| Velocity proxy ×2 + Geyser | Players' entry point; Geyser translates Bedrock to Java |
| Paper servers | Lobby (×2), minigame, PvP, survival and skyblock, each on its own node; empty worlds go to sleep |
| RDS for MariaDB and ElastiCache Serverless for Valkey | Permissions (LuckPerms), stats (Plan) and state shared between proxy replicas, TLS only |
| Prometheus, Grafana, Loki, Alertmanager | Per-team monitoring ([`docs/02-monitoreo.md`](docs/02-monitoreo.md)) |
| IAM | One console user per team (`mc-<team>-equipo`), with no access keys: it can see the whole account's network but can only change resources tagged with its team. Teams work from CloudShell |

The fictional customer's reference architecture (the full-size version, with 3 AZs and Agones) is the design scenario
in [`docs/01-infraestructura.md`](docs/01-infraestructura.md).

## How to set it up

Everything is run from [`infra/`](infra/) with `make`. There is a single team folder (`infra/equipo/`): each team is a
Terraform workspace of that folder.

Before you start, fill in your own values:

| File | What to put |
| --- | --- |
| `infra/cuenta-aws` | The hackathon's AWS account ID (replaces `<ID_CUENTA_AWS>`). Scripts and Terraform refuse to run against any other account |
| `infra/compartido/hackaton.auto.tfvars` | Your own subdomain (replaces `minecraft.example.com`), delegated from the parent domain's DNS |
| `infra/ip-organizacion` | Your organization's public IP (replaces `203.0.113.10`, a documentation address) |
| `infra/compartido/terraform.tfvars` | Budget, alert emails and organizer ARNs (copy from `terraform.tfvars.ejemplo`; not versioned) |
| AWS profile | `PERFIL=<aws-profile>` or `AWS_PROFILE` (defaults to `default`) |

```bash
make -C infra                                   # list all commands
make -C infra probar                            # tests with mocked providers, no AWS needed
# once per account: requisitos, bootstrap, compartido, delegacion, visibilidad, imagen, cuotas, panel
make -C infra todos EQUIPOS="creeper enderman zombie skeleton wither"   # deploy all teams in parallel
make -C infra credenciales EQUIPO=todos         # console password for each team
make -C infra destruir-todos                    # when you're done
```

Step by step in [`infra/README.md`](infra/README.md#primer-despliegue). The **organizer panel**
([`infra/panel/`](infra/panel/README.md), at `https://panel.<domain>`) does the same with buttons: teams (add, deploy,
verify, password, access file, destroy), failures, the validator running in Lambda, "Start the game" and the public
scoreboard. Cognito login with MFA, organizers only.

Other ways to run it:

- **Locally on k3d** ([`infra/local/`](infra/local/README.md)): the same game and monitoring on a laptop, with
  resilience tests.
- **Docker Compose** ([`stack/`](stack/README.md)): the server network to play locally without Kubernetes.

Third-party binaries (Paper, Velocity, plugins, the lobby map) **are not in the repository**: the `descargar.sh`
scripts download them from their source and verify their sha256 (see [`infra/imagenes/`](infra/imagenes/README.md)
and [`stack/externos/LICENCIAS.md`](stack/externos/LICENCIAS.md)).

## Estimated cost

According to [`infra/README.md`](infra/README.md#costo), using public AWS prices for sa-east-1 (São Paulo) checked in
October 2026:

- **≈ US$ 1.12 to 1.17 per team per hour** while running, with Spot nodes, plus data transfer (≈ US$ 1.9 per hour if
  every node ends up On-Demand). In us-east-1, ≈ US$ 0.85 to 0.88.
- **≈ US$ 14 to 16 to test everything** before the event (three test cycles with one team and one test with two).
- During the event, what matters most is how many hours the teams stay up: destroy them when you're done.

Check current prices before budgeting: [EKS](https://aws.amazon.com/eks/pricing/),
[EC2](https://aws.amazon.com/ec2/pricing/on-demand/), [VPC](https://aws.amazon.com/vpc/pricing/),
[ELB](https://aws.amazon.com/elasticloadbalancing/pricing/).

## Repository layout

| Path | What's there |
| --- | --- |
| [`docs/01-infraestructura.md`](docs/01-infraestructura.md) | Reference architecture on AWS: network, compute, data, security, IaC and costs |
| [`docs/02-monitoreo.md`](docs/02-monitoreo.md) | Monitoring: players, latency, health checks, metrics, SLOs and alerts |
| [`docs/03-fallas-hackaton.md`](docs/03-fallas-hackaton.md) | The failures: symptom, solution, per-team variant, sequence and what the validator checks (**with answers**) |
| [`docs/05-escalado-vertical.md`](docs/05-escalado-vertical.md) | Runbook for scaling a server vertically |
| [`docs/07-guion-evento.md`](docs/07-guion-evento.md) | Run sheet for the day: roles, schedule, hints and plan B (**with hints**) |
| [`docs/img/`](docs/img/) | Diagrams (PNG and editable SVG) |
| [`infra/`](infra/README.md) | IaC: bootstrap, shared resources, one EKS cluster per team, Kubernetes modules, images, panel, validator, failures, local environment and tests |
| [`stack/`](stack/README.md) | The server network with Docker Compose, without Kubernetes |
| [`presentacion/`](presentacion/README.md) | The event slides (reveal.js): how it works, the customer, access and the retro for each failure |
| [`tools/`](tools/README.md) | Banner, diagram and video generators, and the cost scoreboard for the projector |
| [`trofeo/`](trofeo/) | Trophy designs for 3D printing (OpenSCAD) |
| [`assets/logo/`](assets/logo/) | Craftech mascot |

## Authors

Designed and built by Francisco De la Cruz and Agustina Wortley, at [Craftech](https://craftech.io).

## License

The code is licensed under the [MIT License](LICENSE). Third-party components keep their own licenses (see the
`LICENCIAS.md` files in `infra/imagenes/*/archivos/`, `stack/externos/` and `presentacion/fuentes/`).

The Craftech name, logo and mascot (`assets/logo/` and wherever they appear) are not covered by the MIT License: they
are Craftech trademarks and may not be used to suggest that Craftech endorses a derivative work.

## Notice

Not an official Minecraft product. Not approved by or associated with Mojang or Microsoft.

The servers are deployed with `EULA=TRUE` (`itzg/minecraft-server` images) and BlueMap with `accept-download: true`:
whoever deploys accepts the [Minecraft EULA](https://www.minecraft.net/en-us/eula). Read it first. Each installation
downloads the Minecraft server and client assets from Mojang; they are not distributed here.
