#!/bin/bash
# Script to run the Nextflow Log Dashboard

# Check if running in a virtual environment
if [ -z "$VIRTUAL_ENV" ]; then
    echo "Warning: Not running in a virtual environment."
    echo "Consider creating one: python -m venv venv && source venv/bin/activate"
fi

# Check if dependencies are installed
if ! python -c "import streamlit, plotly, pandas, watchdog" 2>/dev/null; then
    echo "Installing required dependencies..."
    pip install -r requirements.txt
fi

echo "Starting Nextflow Log Dashboard..."
echo "Access the dashboard at: http://localhost:8501"
echo "Press Ctrl+C to stop the server."

# Run the Streamlit dashboard
streamlit run dashboard.py --server.port 8501 --server.address 0.0.0.0