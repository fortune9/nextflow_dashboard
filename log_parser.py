import re
from datetime import datetime
from typing import Dict, List, Optional
import json

class NextflowLogParser:
    """
    Parser for Nextflow log files that extracts relevant information for dashboard display.
    """
    
    def __init__(self):
        # Regular expression to match Nextflow log format
        # Example format: Nov-21 05:34:53.262 [main] DEBUG nextflow.cli.Launcher - $> nextflow run ...
        self.log_pattern = re.compile(
            r'(\w{3}-\d{2})\s+(\d{2}:\d{2}:\d{2}\.\d{3})\s+\[([^\]]+)\]\s+(\w+)\s+([^-]+)-\s*(.*)'
        )
        
    def parse_log_line(self, line: str) -> Optional[Dict]:
        """
        Parse a single log line and extract structured information.
        
        Args:
            line: A single log line from Nextflow
            
        Returns:
            Dictionary with parsed log information or None if line doesn't match pattern
        """
        match = self.log_pattern.match(line.strip())
        if not match:
            return None
            
        date_str, time_str, thread, level, component, message = match.groups()
        
        # Combine date and time
        timestamp_str = f"{date_str} {time_str}"
        
        return {
            'timestamp': timestamp_str,
            'thread': thread,
            'level': level,
            'component': component.strip(),
            'message': message.strip(),
            'process_info': self._extract_process_info(message),
            'status_info': self._extract_status_info(message)
        }
    
    def _extract_process_info(self, message: str) -> Dict:
        """
        Extract process-related information from the log message.

        Args:
            message: Log message to analyze

        Returns:
            Dictionary containing process information
        """
        process_info = {
            'process_name': None,
            'task_id': None,
            'container': None,
            'work_dir': None,
            'task_name': None,
            'task_tag': None
        }

        # Extract process name (common format: [process_name])
        if ']' in message and '[' in message:
            # Look for pattern like [boring_mcclintock] or [TaskId]
            bracket_content = re.search(r'\[([^\]]+)\]', message)
            if bracket_content:
                content = bracket_content.group(1)
                # Check if it's a task ID (usually numeric or has specific format)
                if content.startswith('task-') or content.replace('.', '').replace('-', '').isdigit():
                    process_info['task_id'] = content
                # Otherwise, it might be a process name
                elif 'process' in content.lower() or len(content) < 30:
                    process_info['process_name'] = content

        # Look for container information
        container_match = re.search(r'container:\s*([^\s,]+)', message, re.IGNORECASE)
        if container_match:
            process_info['container'] = container_match.group(1)

        # Look for work directory
        workdir_match = re.search(r'workDir:\s*([^\s,;)]+)', message, re.IGNORECASE)
        if workdir_match:
            process_info['work_dir'] = workdir_match.group(1).strip()

        # Extract detailed task information from task handler messages
        # Pattern: TaskHandler[id: 28; name: RNASEQPIPELINE:TRIM_FASTQ:FASTQ_EXTRACTUMI (FFPE_237N_Takara.005); status: COMPLETED; ...]
        task_handler_match = re.search(r'TaskHandler\[id:\s*(\d+);\s*name:\s*([^(]+)\s*\(?([^)]*)\)?;\s*status:\s*([^;]+);', message)
        if task_handler_match:
            process_info['task_id'] = task_handler_match.group(1)
            process_info['task_name'] = task_handler_match.group(2).strip()
            process_info['task_tag'] = task_handler_match.group(3).strip() if task_handler_match.group(3).strip() else None

        # Look for work directory (more specific pattern for workDir in task handler)
        workdir_match = re.search(r'workDir:\s*([^\s,\];]+)', message)
        if workdir_match:
            process_info['work_dir'] = workdir_match.group(1).strip()

        # Alternative pattern for task name extraction
        if not process_info['task_name']:
            # Look for common process naming patterns like RNASEQPIPELINE:STEP_NAME
            task_name_match = re.search(r'([A-Z0-9_]+:[A-Z0-9_]+:[A-Z0-9_]+)', message)
            if task_name_match:
                process_info['task_name'] = task_name_match.group(1)

        return process_info
    
    def _extract_status_info(self, message: str) -> Dict:
        """
        Extract status information from the log message.

        Args:
            message: Log message to analyze

        Returns:
            Dictionary containing status information
        """
        status_info = {
            'status': None,
            'duration': None,
            'exit_code': None,
            'error_message': None
        }

        # Check for process status changes
        if 'submitted' in message.lower():
            status_info['status'] = 'SUBMITTED'
        elif 'started' in message.lower():
            status_info['status'] = 'RUNNING'
        elif 'completed' in message.lower():
            status_info['status'] = 'COMPLETED'
        elif 'terminated' in message.lower() or 'failed' in message.lower():
            status_info['status'] = 'FAILED'
        elif 'cached' in message.lower():
            status_info['status'] = 'CACHED'
        elif 'ignored' in message.lower():
            status_info['status'] = 'IGNORED'

        # Extract duration if present
        duration_match = re.search(r'(\d+h\s*)?(\d+m\s*)?(\d+\.\d+s)', message)
        if duration_match:
            status_info['duration'] = duration_match.group(0).strip()

        # Extract exit code from task handler messages
        exit_code_match = re.search(r'exit:\s*(\d+)', message, re.IGNORECASE)
        if exit_code_match:
            status_info['exit_code'] = int(exit_code_match.group(1))

        # Extract error message if present
        error_match = re.search(r'error:\s*([^-;]+)(?:;|$)', message, re.IGNORECASE)
        if error_match:
            error_content = error_match.group(1).strip()
            if error_content.lower() != 'none' and error_content != '-':
                status_info['error_message'] = error_content

        # Extract status from task handler messages (override if TaskHandler pattern found)
        task_handler_status = re.search(r'status:\s*([A-Z]+)', message)
        if task_handler_status:
            status_info['status'] = task_handler_status.group(1)

        return status_info
    
    def parse_log_file(self, file_path: str) -> List[Dict]:
        """
        Parse an entire log file and return a list of structured log entries.
        
        Args:
            file_path: Path to the log file to parse
            
        Returns:
            List of structured log entries
        """
        entries = []
        
        try:
            with open(file_path, 'r', encoding='utf-8') as f:
                for line_num, line in enumerate(f, 1):
                    parsed_entry = self.parse_log_line(line)
                    if parsed_entry:
                        parsed_entry['line_number'] = line_num
                        entries.append(parsed_entry)
        except FileNotFoundError:
            print(f"Log file not found: {file_path}")
        except Exception as e:
            print(f"Error parsing log file {file_path}: {str(e)}")
        
        return entries

    def filter_entries(self, entries: List[Dict], log_level: Optional[str] = None, 
                      component: Optional[str] = None, process_name: Optional[str] = None) -> List[Dict]:
        """
        Filter log entries based on specified criteria.
        
        Args:
            entries: List of log entries to filter
            log_level: Filter by log level (DEBUG, INFO, WARN, ERROR)
            component: Filter by component name
            process_name: Filter by process name
            
        Returns:
            Filtered list of log entries
        """
        filtered = []
        
        for entry in entries:
            if log_level and entry['level'] != log_level:
                continue
            if component and component.lower() not in entry['component'].lower():
                continue
            if process_name and entry['process_info']['process_name'] != process_name:
                continue
            filtered.append(entry)
        
        return filtered

    def get_summary_stats(self, entries: List[Dict]) -> Dict:
        """
        Get summary statistics from the log entries.

        Args:
            entries: List of log entries to analyze

        Returns:
            Dictionary with summary statistics
        """
        if not entries:
            return {}

        stats = {
            'total_entries': len(entries),
            'log_levels': {},
            'components': {},
            'statuses': {},
            'processes': set(),
            'start_time': entries[0]['timestamp'] if entries else None,
            'end_time': entries[-1]['timestamp'] if entries else None
        }

        for entry in entries:
            # Count log levels
            level = entry['level']
            stats['log_levels'][level] = stats['log_levels'].get(level, 0) + 1

            # Count components
            comp = entry['component']
            stats['components'][comp] = stats['components'].get(comp, 0) + 1

            # Count statuses
            status = entry['status_info']['status']
            if status:
                stats['statuses'][status] = stats['statuses'].get(status, 0) + 1

            # Collect unique processes
            if entry['process_info']['process_name']:
                stats['processes'].add(entry['process_info']['process_name'])

        stats['processes'] = list(stats['processes'])
        return stats

    def aggregate_task_info(self, entries: List[Dict]) -> List[Dict]:
        """
        Aggregate task information by workDir to get the latest status for each task
        and calculate duration from submitted to completed time.

        Args:
            entries: List of parsed log entries

        Returns:
            List of aggregated task information
        """
        # Group entries by workDir
        workdir_tasks = {}

        for entry in entries:
            work_dir = entry['process_info']['work_dir']
            if not work_dir:
                continue

            if work_dir not in workdir_tasks:
                workdir_tasks[work_dir] = []

            # Add the entry with timestamp converted for sorting
            workdir_tasks[work_dir].append(entry)

        # For each workDir, find the latest status and calculate duration
        aggregated_tasks = []

        for work_dir, task_entries in workdir_tasks.items():
            # Sort entries by timestamp to get the latest status
            sorted_entries = sorted(task_entries, key=lambda x: x['timestamp'])

            # The latest entry contains the final status for this task
            latest_entry = sorted_entries[-1]

            # Look for the first SUBMITTED status to calculate duration
            submitted_entry = None
            for entry in sorted_entries:
                if entry['status_info']['status'] == 'SUBMITTED':
                    submitted_entry = entry
                    break

            # Calculate duration if we have both submitted and completed times
            duration = None
            if submitted_entry and latest_entry['status_info']['status'] in ['COMPLETED', 'FAILED']:
                try:
                    # Parse the timestamps to calculate duration
                    # Format: Nov-21 05:34:53.262
                    date_part = submitted_entry['timestamp'].split()[0]

                    # Parse the time strings
                    submitted_time_str = f"{date_part} {submitted_entry['timestamp'].split(' ', 1)[1]}"
                    latest_time_str = f"{date_part} {latest_entry['timestamp'].split(' ', 1)[1]}"

                    # Parse times (adding current year since it's not in the log)
                    import datetime
                    current_year = datetime.datetime.now().year
                    submitted_dt = datetime.datetime.strptime(f"{current_year} {submitted_time_str}", "%Y %b-%d %H:%M:%S.%f")
                    latest_dt = datetime.datetime.strptime(f"{current_year} {latest_time_str}", "%Y %b-%d %H:%M:%S.%f")

                    duration = latest_dt - submitted_dt
                    duration = str(duration)
                except:
                    # If parsing fails, use None
                    duration = None

            task_info = {
                'work_dir': work_dir,
                'task_name': latest_entry['process_info']['task_name'],
                'task_tag': latest_entry['process_info']['task_tag'],
                'task_id': latest_entry['process_info']['task_id'],
                'status': latest_entry['status_info']['status'],
                'exit_code': latest_entry['status_info'].get('exit_code'),
                'error_message': latest_entry['status_info'].get('error_message'),
                'submitted_time': submitted_entry['timestamp'] if submitted_entry else None,
                'completed_time': latest_entry['timestamp'],
                'duration': duration,
                'process_info': latest_entry['process_info'],
                'status_info': latest_entry['status_info']
            }

            aggregated_tasks.append(task_info)

        return aggregated_tasks