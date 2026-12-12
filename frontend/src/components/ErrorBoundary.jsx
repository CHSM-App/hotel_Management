import { Component } from 'react';

// Shows what broke instead of a blank page. Wrap a page that should fail on its own.
export default class ErrorBoundary extends Component {
  state = { error: null };

  static getDerivedStateFromError(error) {
    return { error };
  }

  render() {
    const { error } = this.state;
    if (!error) return this.props.children;
    return (
      <div className="dash-card">
        <div className="dash-state">
          <p><b>This page could not be shown.</b></p>
          <pre style={{ whiteSpace: 'pre-wrap', textAlign: 'left', fontSize: 12 }}>{String(error?.stack || error?.message || error).slice(0, 1200)}</pre>
        </div>
      </div>
    );
  }
}
