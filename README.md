# Nextflow Dashboard

An interactive R/Shiny dashboard for visualizing Nextflow pipeline execution logs.

## Features

- **Run overview**: High-level summary with status, workflow stats, peak resources, and concurrent tasks timeline
- **Task explorer**: Filterable table of all task attempts with detailed view and retry history
- **Multiple sources**: Upload local log files or fetch from S3
- **Auto-refresh**: Optional polling for in-progress runs

## Installation

### Prerequisites

- R ≥ 4.1
- AWS credentials configured in `~/.aws/credentials` (for S3 sources only)

### Install dependencies

```r
# Core dependencies
install.packages(c(
  "shiny", "bslib", "DT", "tibble", "ggplot2", "plotly",
  "golem", "ini", "paws.storage"
))

# Optional: development tools
install.packages("devtools")
```

### Install the package

```r
install.packages("remotes")
remotes::install_github("fortune9/nextflow_dashboard")
```

## Usage

### Launch the app

```r
# From the R console
nextflowDashboard::run_app()
```

Or if developing:

```r
devtools::load_all()
run_app()
```

The app will open in your default browser.

### Loading data

**Option 1: Upload a local file**
1. Select "Upload file" in the sidebar
2. Choose your `.nextflow.log` file
3. Click "Load"

**Option 2: S3 URI**
1. Select "S3 URI" in the sidebar
2. Enter the S3 path (e.g., `s3://my-bucket/path/to/.nextflow.log`)
3. Select your AWS profile
4. Click "Load"

### Auto-refresh for in-progress runs

Enable the "Auto refresh" checkbox and adjust the interval slider to poll the log file periodically. Useful for monitoring running pipelines.

## Development

### Running tests

```r
testthat::test_dir("tests/testthat")
```

### Package check

```r
devtools::check()
```

## Log format support

This dashboard parses standard Nextflow log output (`.nextflow.log`). It has been tested with:
- **Executors**: `local`, `awsbatch`
- **Nextflow versions**: 21.x, 22.x, 23.x, 24.x

Parsing is defensive and never throws — incomplete or malformed logs will show a partial view with an "unknown" status.

## Project structure

```
nextflow_dashboard/
├── R/
│   ├── app_*.R            # Golem app skeleton
│   ├── fct_parse_log.R    # Core log parser
│   ├── mod_*.R            # Shiny modules (overview, tasks, source, refresh)
│   └── utils_*.R          # Helpers (ANSI stripping, S3 download)
├── tests/
│   └── testthat/
│       ├── fixtures/      # Reference log files
│       └── test-*.R       # Golden-value tests
├── inst/app/www/          # Static assets
└── DESCRIPTION            # Package metadata
```

## License

MIT
